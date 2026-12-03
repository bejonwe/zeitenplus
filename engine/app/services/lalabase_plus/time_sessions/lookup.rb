# frozen_string_literal: true

module LalabasePlus
  module TimeSessions
    # The one lookup of a single time entry for the plus surfaces.
    #
    # A record is found without a tenant (a token may reach several organisations)
    # and then bounded by the token's reach, which covers both the organisation and
    # the project. Missing, out of reach and foreign all answer nil, so the caller's
    # 404 says nothing about which organisation holds the id.
    #
    # Rights stay with the caller: this object answers "can it be found", never
    # "may it be read/changed" (that is TimeSessionPolicy, under the record's own
    # tenant).
    module Lookup
      module_function

      # @return [TimeSession, nil]
      def call(id:, reach:)
        return nil if reach.nil?
        return nil unless ::Lalabase::Uuid.valid?(id)

        session = ActsAsTenant.without_tenant do
          ::TimeSession.includes(:creator, :project, :ticket).find_by(id: id)
        end
        return nil if session.nil?
        return nil unless reach.project_id?(session.organisation_id, session.project_id)

        session
      end
    end
  end
end
