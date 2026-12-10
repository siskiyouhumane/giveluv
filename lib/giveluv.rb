# frozen_string_literal: true

require "givebutter"
require "shelterluv"

require_relative "giveluv/version"
require_relative "giveluv/errors"
require_relative "giveluv/email"
require_relative "giveluv/phone"
require_relative "giveluv/gift"
require_relative "giveluv/paths"
require_relative "giveluv/config"
require_relative "giveluv/exclusions"
require_relative "giveluv/store"
require_relative "giveluv/spreadsheet"
require_relative "giveluv/table"
require_relative "giveluv/columns"
require_relative "giveluv/person"
require_relative "giveluv/contact_address"
require_relative "giveluv/contact"
require_relative "giveluv/directory"
require_relative "giveluv/lookup"
require_relative "giveluv/shelterluv_api"
require_relative "giveluv/shelterluv_export"
require_relative "giveluv/givebutter_api"
require_relative "giveluv/givebutter_export"
require_relative "giveluv/import_file"
require_relative "giveluv/mightycause_export"
require_relative "giveluv/shelterluv_donations_export"
require_relative "giveluv/changes"
require_relative "giveluv/sync"
require_relative "giveluv/report"
require_relative "giveluv/conflicts"
require_relative "giveluv/resolve"
require_relative "giveluv/cli"

# Syncs Shelterluv people into Givebutter contacts, and records the gifts in Shelterluv donation reports
# and Mightycause exports on them.
module Giveluv
end
