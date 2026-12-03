# frozen_string_literal: true

module LalabasePlus
  module Api
    module V1
      # The organisation's email routing rules: GET is the n8n pipeline's read,
      # the three writes are organisation admin writes.
      #
      # Rules are ordered by position (then creation), so the pipeline can stop
      # at the first match without inventing an order of its own.
      class EmailRoutingRulesController < BaseController
        before_action :set_organisation
        before_action :require_admin_writes!, only: %i[create update destroy]

        def index
          with_organisation_scope(@organisation) do
            rules = policy_scope(LalabasePlus::EmailRoutingRule)
                    .where(organisation_id: @organisation.id)
                    .ordered
            render json: { data: rules.map { |rule| serialize(rule) } }
          end
        end

        def create
          with_organisation_scope(@organisation) do
            rule = LalabasePlus::EmailRoutingRule.new(organisation: @organisation)
            rule.assign_attributes(rule_params)
            authorize rule

            if rule.save
              render json: { data: serialize(rule) }, status: :created
            else
              render_rule_errors(rule)
            end
          end
        end

        def update
          with_organisation_scope(@organisation) do
            rule = LalabasePlus::EmailRoutingRule.find(params[:id])
            authorize rule
            rule.assign_attributes(rule_params)

            if rule.save
              render json: { data: serialize(rule) }
            else
              render_rule_errors(rule)
            end
          end
        end

        def destroy
          with_organisation_scope(@organisation) do
            rule = LalabasePlus::EmailRoutingRule.find(params[:id])
            authorize rule
            rule.destroy!
            head :no_content
          end
        end

        private

        def set_organisation
          organisation = Organisation.find_by(id: params[:organisation_id])
          raise ActiveRecord::RecordNotFound unless organisation

          raise ActiveRecord::RecordNotFound unless current_token.accessible_organisation?(organisation)

          @organisation = organisation
        end

        def rule_params
          source = params[:email_routing_rule].presence || params
          source.permit(:position, :sender_pattern, :subject_pattern, :project_id)
        end

        def serialize(rule)
          {
            id: rule.id,
            organisation_id: rule.organisation_id,
            position: rule.position,
            sender_pattern: rule.sender_pattern,
            subject_pattern: rule.subject_pattern,
            project_id: rule.project_id,
            created_at: rule.created_at.iso8601,
            updated_at: rule.updated_at.iso8601
          }
        end

        # Coded refusals, as the REST surface promises: a pattern that does not
        # compile and a project outside the organisation are told apart.
        def render_rule_errors(rule)
          code = if rule.errors.of_kind?(:sender_pattern, :invalid_pattern) ||
                    rule.errors.of_kind?(:subject_pattern, :invalid_pattern)
                   'pattern_invalid'
                 elsif rule.errors.of_kind?(:project, :outside_organisation)
                   'project_outside_organisation'
                 elsif rule.errors.of_kind?(:base, :pattern_required)
                   'pattern_required'
                 else
                   'validation_failed'
                 end

          render_error(error: 'validation_failed', code: code,
                       message: I18n.t("lalabase_plus.errors.#{code}"),
                       errors: rule.errors.full_messages, status: :unprocessable_entity)
        end
      end
    end
  end
end
