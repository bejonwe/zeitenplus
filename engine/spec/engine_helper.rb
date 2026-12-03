# frozen_string_literal: true

# Boots the host application's RSpec setup for the engine's specs and adds the
# engine's own helpers.
require File.expand_path('../../../spec/rails_helper', __dir__)
require File.expand_path('support/api_helpers', __dir__)
require File.expand_path('support/status_option_helpers', __dir__)

# The engine's route mounting (LalabasePlus::Boot) finalises routes inside an
# after_initialize block. In this test boot, Devise's Warden serializers never
# get registered, so Warden stores the User OBJECT in the session; a real
# browser turns it into a Hash on the next request and every later request sees
# a Hash as `current_user`. Devise's own serializers are exactly the two
# methods below. Registering them here makes multi-request engine specs (the
# S7.4 browser spec, above all) behave like a real Devise session.
unless Warden::SessionSerializer.method_defined?(:user_serialize)
  Warden::Manager.serialize_into_session(:user) do |record|
    record.class.serialize_into_session(record)
  end
  Warden::Manager.serialize_from_session(:user) do |args|
    User.serialize_from_session(*args)
  end
end
