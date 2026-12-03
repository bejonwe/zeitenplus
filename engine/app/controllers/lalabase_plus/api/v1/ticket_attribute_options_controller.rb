# frozen_string_literal: true

module LalabasePlus
  module Api
    module V1
      # R3: edit one option of a project's select/multiselect ticket attribute
      # definition through /api/plus/v1. Organisation admin write (R9) on top of
      # ProjectPolicy#update?; the write itself is the engine actor, so REST and
      # MCP+ share the rule.
      #
      #   POST  .../options                  { value, labels|label, color?, system_functions?, position? }
      #   PATCH .../options/:value           same body; `value` renames the key
      #   POST  .../options/:value/merge     { into: "<value>" }
      #
      # `:ticket_attribute_definition_id` accepts the definition's id or its name
      # (`status`).
      class TicketAttributeOptionsController < BaseController
        idempotent :create, :update, :merge

        ERROR_STATUS = {
          invalid_system_function: :unprocessable_entity,
          invalid_color: :unprocessable_entity,
          value_invalid: :unprocessable_entity,
          option_in_use: :conflict,
          source_equals_target: :unprocessable_entity,
          source_not_found: :unprocessable_entity,
          target_not_found: :unprocessable_entity,
          validation_failed: :unprocessable_entity
        }.freeze

        around_action :with_project

        before_action :require_admin_writes!
        before_action :set_definition

        def create
          authorize @project, :update?
          render_saved(save_option(nil))
        end

        def update
          authorize @project, :update?
          return render_not_found unless option_value?(params[:option_value])

          render_saved(save_option(params[:option_value]))
        end

        def merge
          authorize @project, :update?
          actor = LalabasePlus::Actors::MergeTicketAttributeOption.new(
            attribute_definition: @definition,
            source_value: params[:option_value],
            target_value: params[:into].to_s,
            current_user: current_user
          )
          result = actor.call
          return render_actor_failure(result) unless result.success?

          render json: {
            data: {
              definition: serialize_definition(@definition.reload),
              removed: params[:option_value],
              into: params[:into].to_s,
              updated_count: actor.updated_count
            }
          }
        end

        private

        def with_project
          project = ActsAsTenant.without_tenant { Project.find_by(id: params[:project_id]) }
          with_project_scope(project) do
            @project = project
            yield
          end
        end

        def set_definition
          raw = params[:ticket_attribute_definition_id].to_s
          scope = @project.ticket_attribute_definitions
          @definition = if Lalabase::Uuid.valid?(raw)
                          scope.find_by(id: raw)
                        else
                          scope.find_by(name: raw)
                        end
          raise ActiveRecord::RecordNotFound if @definition.nil?
        end

        def save_option(previous_value)
          LalabasePlus::Actors::SaveTicketAttributeOption.new(
            attribute_definition: @definition,
            value: option_params[:value].presence || previous_value,
            previous_value: previous_value,
            label: option_params[:label],
            labels: option_params[:labels]&.to_h,
            color: option_params[:color],
            system_functions: option_params[:system_functions],
            position: option_params[:position],
            current_user: current_user
          )
        end

        def option_params
          @option_params ||= params.permit(:value, :label, :color, :position, labels: {}, system_functions: [])
        end

        def option_value?(value)
          @definition.allowed_values.any? { |option| option['value'] == value }
        end

        def render_saved(actor)
          result = actor.call
          return render_actor_failure(result) unless result.success?

          render json: {
            data: {
              definition: serialize_definition(@definition.reload),
              option: actor.option,
              created: actor.created?
            }
          }, status: actor.created? ? :created : :ok
        end

        def render_actor_failure(result)
          render_error(
            error: result.code,
            code: result.code.to_s,
            errors: result.errors,
            status: ERROR_STATUS.fetch(result.code, :unprocessable_entity)
          )
        end

        def render_not_found
          render_error(error: 'not_found', status: :not_found)
        end

        def serialize_definition(definition)
          {
            id: definition.id,
            name: definition.name,
            field_type: definition.field_type,
            labels: definition.labels,
            options: definition.options,
            section: definition.section,
            position: definition.position,
            system: definition.system?
          }
        end
      end
    end
  end
end
