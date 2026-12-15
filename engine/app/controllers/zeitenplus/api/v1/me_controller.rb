# frozen_string_literal: true

module Zeitenplus
  module Api
    module V1
      # GET /api/plus/v1/me — the core identity and token answer, plus what this
      # server adds: the engine version and whether the token may make
      # organisation admin writes (R9; false until S8 grants it).
      #
      # The core MeController renders its payload inline, so the fields are
      # repeated here. spec/requests/api/plus/me_spec.rb compares both answers
      # field by field, which is what keeps them from drifting.
      class MeController < BaseController
        # Pure whoami: identity and scope come from the token itself, there is no
        # foreign record to authorize. Same opt-out as the core endpoint.
        skip_after_action :verify_authorized

        def show
          render json: {
            data: {
              user: serialize_user(current_user),
              token: serialize_token(current_token),
              scoped_organisations: serialize_scoped_organisations(current_token),
              api_version: ::Api::V1::Capabilities::API_VERSION,
              capabilities: ::Api::V1::Capabilities.names,
              push: {
                enabled: ::SystemSetting.push_delivery_enabled?,
                hosts: ::Lalabase::InstanceSettings.push_hosts
              },
              plus_version: Zeitenplus::VERSION,
              admin_writes: Zeitenplus::Permissions.admin_writes?(current_token)
            }
          }
        end

        private

        def serialize_user(user)
          { id: user.id, email: user.email, display_name: user.display_name }
        end

        def serialize_token(token)
          {
            id: token.id,
            name: token.name,
            prefix: token.token_prefix,
            all_organisations: token.all_organisations?,
            read_only: token.read_only?,
            kind: token.kind,
            expires_at: token.expires_at.iso8601,
            ends_at: token.ends_at&.iso8601,
            last_used_at: token.last_used_at&.iso8601
          }
        end

        def serialize_scoped_organisations(token)
          scopes = token.organisation_scopes
          names = ::Organisation.where(id: scopes.map(&:organisation_id)).pluck(:id, :name).to_h
          scopes.map do |scope|
            payload = {
              id: scope.organisation_id,
              name: names[scope.organisation_id],
              all_projects: scope.all_projects?
            }
            payload[:scoped_project_ids] = token.linked_project_ids(scope.organisation_id) unless scope.all_projects?
            payload
          end
        end
      end
    end
  end
end
