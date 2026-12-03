# frozen_string_literal: true

# Boots the host application's RSpec setup for the engine's specs and adds the
# engine's own helpers.
require File.expand_path('../../../spec/rails_helper', __dir__)
require File.expand_path('support/api_helpers', __dir__)
require File.expand_path('support/status_option_helpers', __dir__)
