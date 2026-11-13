# frozen_string_literal: true

require "zip"

module Giveluv
  module TestSupport
    # Writes a one-sheet .xlsx the way exporters do: text in the shared string
    # table, numbers inline, dates as serial numbers carrying a date style.
    module Xlsx
      # A string stored in the cell itself rather than the shared string table.
      Inline = Struct.new(:text)

      # A shared string made of formatted runs, as Excel writes mixed formatting.
      Rich = Struct.new(:runs)

      EPOCHS = { false => Time.utc(1899, 12, 30), true => Time.utc(1904, 1, 1) }.freeze

      module_function

      # `date_format` is a built-in number format id or a custom format code.
      # `sheet` is where the worksheet is stored inside the file.
      def write(path, rows, date_format: 14, date1904: false, sheet: "worksheets/sheet1.xml")
        strings = []
        sheet_xml = sheet_xml(rows, strings, EPOCHS.fetch(date1904))
        buffer = Zip::OutputStream.write_buffer do |zip|
          parts(sheet, date_format, date1904).merge("xl/#{sheet}" => sheet_xml,
                                                    "xl/sharedStrings.xml" => strings_xml(strings))
                                             .each { |name, xml| zip.put_next_entry(name) && zip.write(xml) }
        end
        File.binwrite(path, buffer.string)
        path
      end

      def sheet_xml(rows, strings, epoch)
        body = rows.each_with_index.map do |cells, row|
          values = cells.each_with_index.filter_map do |value, column|
            cell("#{column_letter(column)}#{row + 1}", value, strings, epoch)
          end
          %(<row r="#{row + 1}">#{values.join}</row>)
        end
        %(<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>#{body.join}</sheetData></worksheet>)
      end

      def cell(reference, value, strings, epoch)
        return nil if value.nil?
        return %(<c r="#{reference}" t="inlineStr"><is><t>#{escape(value.text)}</t></is></c>) if value.is_a?(Inline)

        attributes, stored = encode(value, strings, epoch)
        %(<c r="#{reference}"#{attributes}><v>#{stored}</v></c>)
      end

      # The cell's extra attributes and the value stored in it.
      def encode(value, strings, epoch)
        case value
        when String, Rich then [%( t="s"), (strings << value).size - 1]
        when true, false then [%( t="b"), value ? 1 : 0]
        when Time then [%( s="1"), (value - epoch) / 86_400.0]
        when Numeric then ["", value]
        else raise ArgumentError, "can't write #{value.inspect} to a cell"
        end
      end

      def strings_xml(strings)
        items = strings.map do |string|
          if string.is_a?(Rich)
            "<si>#{string.runs.map { |run| "<r><rPr><b/></rPr><t>#{escape(run)}</t></r>" }.join}</si>"
          else
            "<si><t>#{escape(string)}</t></si>"
          end
        end
        %(<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">#{items.join}</sst>)
      end

      def styles_xml(date_format)
        custom = date_format.is_a?(String)
        format_id = custom ? 164 : date_format
        code = date_format.to_s.encode(xml: :attr)
        formats = custom ? %(<numFmts count="1"><numFmt numFmtId="164" formatCode=#{code}/></numFmts>) : ""
        <<~XML
          <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">#{formats}
            <cellXfs count="2"><xf numFmtId="0"/><xf numFmtId="#{format_id}" applyNumberFormat="1"/></cellXfs>
          </styleSheet>
        XML
      end

      def parts(sheet, date_format, date1904)
        {
          "[Content_Types].xml" => %(<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"/>),
          "_rels/.rels" => %(<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"/>),
          "xl/workbook.xml" => <<~XML,
            <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"
                      xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
              <workbookPr#{' date1904="1"' if date1904}/>
              <sheets><sheet name="Worksheet" sheetId="1" r:id="rId1"/></sheets>
            </workbook>
          XML
          "xl/_rels/workbook.xml.rels" => <<~XML,
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
              <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="#{sheet}"/>
            </Relationships>
          XML
          "xl/styles.xml" => styles_xml(date_format)
        }
      end

      def column_letter(index)
        letters = +""
        loop do
          letters.prepend((65 + (index % 26)).chr)
          index = (index / 26) - 1
          break if index.negative?
        end
        letters
      end

      def escape(text)
        text.to_s.encode(xml: :text)
      end
    end
  end
end
