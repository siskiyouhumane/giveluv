# frozen_string_literal: true

require_relative "giveluv/version"
require_relative "giveluv/errors"
require_relative "giveluv/email"
require_relative "giveluv/phone"
require_relative "giveluv/gift"
require_relative "giveluv/paths"
require_relative "giveluv/config"
require_relative "giveluv/exclusions"
require_relative "giveluv/store"
require_relative "giveluv/http"
require_relative "giveluv/spreadsheet"
require_relative "giveluv/table"
require_relative "giveluv/shelterluv/person"
require_relative "giveluv/shelterluv/client"
require_relative "giveluv/shelterluv/export"
require_relative "giveluv/givebutter/address"
require_relative "giveluv/givebutter/contact"
require_relative "giveluv/givebutter/directory"
require_relative "giveluv/givebutter/client"
require_relative "giveluv/givebutter/export"
require_relative "giveluv/givebutter/import_file"
require_relative "giveluv/mightycause/export"
require_relative "giveluv/changes"
require_relative "giveluv/sync"
require_relative "giveluv/report"
require_relative "giveluv/conflicts"
require_relative "giveluv/resolve"
require_relative "giveluv/cli"

# Syncs Shelterluv people, and donors from Mightycause exports, into Givebutter contacts.
module Giveluv
end
