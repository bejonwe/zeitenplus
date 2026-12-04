# frozen_string_literal: true

# Boots the host application's RSpec setup for the engine's specs and adds the
# engine's own helpers. Resolve across symlinks when linked into ./upstream.
rails_helper = [
  File.expand_path('../../../spec/rails_helper.rb', __dir__),
  File.expand_path('../../upstream/spec/rails_helper.rb', __dir__),
  File.expand_path('spec/rails_helper.rb', Dir.pwd)
].find { |path| File.exist?(path) }
raise 'Could not locate host spec/rails_helper.rb' unless rails_helper

require rails_helper
require File.expand_path('support/api_helpers', __dir__)
require File.expand_path('support/status_option_helpers', __dir__)
