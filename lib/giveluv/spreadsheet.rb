# frozen_string_literal: true

require "rexml/document"
require "zip"

module Giveluv
  # Reads the first worksheet of an .xlsx file into rows of plain Ruby values:
  # strings, integers, floats, true and false, and Time for cells formatted as
  # dates. It covers what exported reports contain; it is not a general
  # spreadsheet library.
  class Spreadsheet
    WORKBOOK = "xl/workbook.xml"
    WORKBOOK_RELS = "xl/_rels/workbook.xml.rels"
    SHARED_STRINGS = "xl/sharedStrings.xml"
    STYLES = "xl/styles.xml"
    DEFAULT_SHEET = "xl/worksheets/sheet1.xml"

    # Excel's built-in number formats that display a date or a time.
    DATE_FORMAT_IDS = [*14..22, *27..36, *45..47, *50..58].freeze

    # A custom format displays a date if, outside quoted text and bracketed
    # options, it uses a day, month, year or hour code.
    DATE_FORMAT_CODE = /[dmyh]/i
    FORMAT_LITERALS = /"[^"]*"|\[[^\]]*\]/

    SECONDS_PER_DAY = 86_400

    # Returns the rows of the first sheet as arrays. A cell the file leaves
    # out is nil, so every row's values line up with the header row's.
    def self.read(path)
      Zip::File.open(path) { |zip| new(zip).rows }
    rescue Zip::Error => e
      raise ExportError, "#{path} is not a spreadsheet: #{e.message}"
    end

    def initialize(zip)
      @zip = zip
      @workbook = document(WORKBOOK)
      @epoch = date1904? ? Time.utc(1904, 1, 1) : Time.utc(1899, 12, 30)
      @strings = shared_strings
      @date_styles = date_styles
    end

    def rows
      elements(document(sheet_path), "sheetData/row").map { |row| cells(row) }
    end

    private

    # REXML's `//` searches are slow on a big sheet, so every lookup walks an
    # explicit path from the document root.
    def elements(parent, path)
      parent = parent.root if parent.is_a?(REXML::Document)
      parent.elements.to_a(path)
    end

    def cells(row)
      elements(row, "c").each_with_object([]) do |cell, values|
        values[column_index(cell.attributes["r"])] = value_of(cell)
      end
    end

    # "A" is column 0, "Z" is 25, "AA" is 26.
    def column_index(reference)
      reference[/\A[A-Z]+/].each_char.reduce(0) { |index, letter| (index * 26) + (letter.ord - 64) } - 1
    end

    # A cell's `t` attribute says how to read it; a cell without one is a number.
    def value_of(cell)
      raw = cell.elements["v"]&.text
      case cell.attributes["t"]
      when "s" then @strings[raw.to_i]
      when "inlineStr" then text_of(cell.elements["is"])
      when "str", "b", "d", "e" then literal(cell.attributes["t"], raw)
      else number(raw, cell.attributes["s"].to_i)
      end
    end

    # Formula text, booleans, ISO dates, and errors (which read as nil).
    def literal(type, raw)
      case type
      when "str" then raw
      when "b" then raw == "1"
      when "d" then Time.iso8601(raw)
      end
    end

    def number(raw, style)
      return nil if raw.nil?

      value = Float(raw)
      return @epoch + (value * SECONDS_PER_DAY).round if @date_styles.include?(style)

      value == value.to_i ? value.to_i : value
    end

    # The text of a cell or shared string, including rich-text runs.
    def text_of(element)
      return "" if element.nil?

      text = +""
      element.each_recursive { |child| text << child.text.to_s if child.name == "t" }
      text
    end

    def shared_strings
      return [] unless @zip.find_entry(SHARED_STRINGS)

      elements(document(SHARED_STRINGS), "si").map { |si| text_of(si) }
    end

    # The indexes into the workbook's cell styles that display a date.
    def date_styles
      return Set.new unless @zip.find_entry(STYLES)

      styles = document(STYLES)
      custom = custom_formats(styles)
      formats = elements(styles, "cellXfs/xf").map { |xf| xf.attributes["numFmtId"].to_i }
      formats.each_index.select { |index| date_format?(formats[index], custom) }.to_set
    end

    # The number formats the workbook defines itself, by id.
    def custom_formats(styles)
      elements(styles, "numFmts/numFmt").to_h do |format|
        [format.attributes["numFmtId"].to_i, format.attributes["formatCode"].to_s]
      end
    end

    def date_format?(id, custom)
      return true if DATE_FORMAT_IDS.include?(id)

      custom.key?(id) && custom[id].gsub(FORMAT_LITERALS, "").match?(DATE_FORMAT_CODE)
    end

    def date1904?
      elements(@workbook, "workbookPr").any? { |properties| properties.attributes["date1904"] == "1" }
    end

    # The first sheet listed in the workbook, found through its relationship.
    def sheet_path
      target = first_sheet_target
      return DEFAULT_SHEET if target.nil?

      target.start_with?("/") ? target.delete_prefix("/") : "xl/#{target}"
    end

    # The relationship target of the first sheet, as written in the workbook.
    def first_sheet_target
      sheet = elements(@workbook, "sheets/sheet").first
      return nil if sheet.nil? || !@zip.find_entry(WORKBOOK_RELS)

      id = sheet.attributes["r:id"]
      relationship = elements(document(WORKBOOK_RELS), "Relationship").find { |rel| rel.attributes["Id"] == id }
      relationship&.attributes&.[]("Target")
    end

    def document(name)
      entry = @zip.find_entry(name)
      raise ExportError, "#{@zip.name} is missing #{name}; is it an .xlsx file?" if entry.nil?

      REXML::Document.new(entry.get_input_stream.read)
    end
  end
end
