# frozen_string_literal: true

module LalabasePlus
  module Api
    module V1
      module Organisations
        # The tag directory and its three admin writes, under
        # /api/plus/v1/organisations/:organisation_id/tags.
        #
        # Read: every organisation member the token reaches may list the tags
        # (TagPolicy::Scope narrows non-admins to the tags used in projects they
        # may read, and LalabasePlus::Tags::Listing narrows a project-limited
        # token further). Writes: the R9 permission on the token, an account
        # admin behind it (TagPolicy), and one shared rule object with MCP+
        # (LalabasePlus::Tags::Admin). A tag of another organisation is not
        # found, never forbidden.
        class TagsController < BaseController
          before_action :require_admin_writes!, only: %i[update merge destroy]

          idempotent :update, :merge, :destroy

          # GET /api/plus/v1/organisations/:organisation_id/tags
          def index
            with_organisation_scope(organisation) do
              rows = LalabasePlus::Tags::Listing.new(
                relation: policy_scope(Tag), token: current_token, organisation: organisation
              ).rows

              render json: { data: rows.map { |tag| LalabasePlus::Tags::Serializer.call(tag) } }
            end
          end

          # PATCH /api/plus/v1/organisations/:organisation_id/tags/:id
          def update
            with_organisation_scope(organisation) do
              tag = find_tag
              authorize tag

              outcome = LalabasePlus::Tags::Admin.rename(tag: tag, name: name_param, actor: current_user)
              return render_outcome(outcome) unless outcome.success?

              render json: { data: LalabasePlus::Tags::Serializer.call(outcome.tag) }
            end
          end

          # POST /api/plus/v1/organisations/:organisation_id/tags/:id/merge
          def merge
            with_organisation_scope(organisation) do
              source = find_tag
              authorize source

              target = merge_target
              return render_no_target unless target

              outcome = LalabasePlus::Tags::Admin.merge(source: source, target: target, actor: current_user)
              if outcome.success?
                render json: {
                  data: {
                    source: { id: source.id, name: source.name },
                    target: LalabasePlus::Tags::Serializer.call(outcome.tag),
                    affected: outcome.counts,
                    duplicates: outcome.duplicates
                  }
                }
              else
                render_outcome(outcome)
              end
            end
          end

          # DELETE /api/plus/v1/organisations/:organisation_id/tags/:id
          def destroy
            with_organisation_scope(organisation) do
              tag = find_tag
              authorize tag

              name = tag.name
              id = tag.id
              outcome = LalabasePlus::Tags::Admin.destroy(tag: tag, actor: current_user)
              return render_outcome(outcome) unless outcome.success?

              render json: { data: { id: id, name: name, deleted: true, affected: outcome.counts } }
            end
          end

          private

          def organisation
            @organisation ||= Organisation.find(params[:organisation_id])
          end

          # Bounded by the tenant the scope sets: a tag of another organisation is
          # not found.
          def find_tag
            Tag.find_by(id: params[:id]) || raise(ActiveRecord::RecordNotFound)
          end

          # The policy scope again, so a target outside the caller's tags is no
          # target (a foreign organisation's id included).
          def merge_target
            id = params[:into]
            return nil unless id.is_a?(String)

            policy_scope(Tag).find_by(id: id)
          end

          def name_param
            name = params[:name]
            name.is_a?(String) ? name : ''
          end

          def render_no_target
            render_error(error: 'no_target', errors: [I18n.t('services.actors.merge_tags.no_target')],
                         status: :unprocessable_entity)
          end

          def render_outcome(outcome)
            status = outcome.code == :not_found ? :not_found : :unprocessable_entity
            render_error(error: outcome.code.to_s, errors: [outcome.message], status: status)
          end
        end
      end
    end
  end
end
