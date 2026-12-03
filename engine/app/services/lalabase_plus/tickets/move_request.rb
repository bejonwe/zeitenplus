# frozen_string_literal: true

# The one rule of a ticket move through a token: MCP+ move_ticket and
# POST /api/plus/v1/tickets/:id/move both move through it, so the two surfaces
# cannot drift (R5). The move itself stays with Actors::MoveTicket, the actor the
# web dialog uses; this object resolves the target inside the token's reach,
# refuses a target that is already the source, and maps the actor's coded
# failures onto the move's own vocabulary.
#
# Entry point: call
#
# Rights stay with the callers, as they do for Tickets::Change: REST authorizes
# the ticket (:move?) and the target (ProjectPolicy#area_access?(:tickets,
# :write)), MCP does the same through Base.authorize! and ProjectPolicy.
# `reach` is only the token's scope (PersonalAccessToken::Reach), not a
# permission, so a caller without a token passes nil and the policy is the only
# limit.
#
# A target outside the ticket's organisation, outside the token's reach, or no
# project at all reads the same: :target_not_reachable. The callers report it as
# not found, never as a refusal that would disclose the target exists.
module LalabasePlus
  module Tickets
    class MoveRequest
      # Why a move or a preflight does nothing. The first three are the move's
      # own; :has_hierarchy and :conflict come from Actors::MoveTicket (through
      # Tickets::Mover), unchanged.
      REFUSALS = %i[same_project target_not_reachable has_hierarchy conflict].freeze

      # What a preflight or a move came to. `failure` is nil on success, one of
      # REFUSALS, or whatever code the actor answered when the failure was
      # unexpected.
      Outcome = Struct.new(:failure, :impact, :ticket, :target_project, keyword_init: true) do
        def success?
          failure.nil?
        end

        def refused?
          REFUSALS.include?(failure)
        end
      end

      def self.call(**kwargs)
        new(**kwargs).call
      end

      def initialize(ticket:, target_project_id:, current_user:, reach: nil)
        @ticket = ticket
        @target_project_id = target_project_id.to_s
        @current_user = current_user
        @reach = reach
        @target_project = resolve_target
      end

      attr_reader :ticket, :target_project

      # The impact of a move without moving (the web dialog's preflight).
      def preflight
        return Outcome.new(failure: :same_project, target_project: @target_project) if same_project?
        return Outcome.new(failure: :target_not_reachable) if @target_project.nil?

        Outcome.new(impact: actor.preflight, target_project: @target_project)
      end

      # Moves the ticket. A refused move writes nothing.
      def call
        return Outcome.new(failure: :same_project, target_project: @target_project) if same_project?
        return Outcome.new(failure: :target_not_reachable) if @target_project.nil?

        result = actor.call
        return Outcome.new(ticket: result.resource, target_project: @target_project) if result.success?

        Outcome.new(failure: result.code)
      end

      private

      def actor
        @actor ||= ::Actors::MoveTicket.new(ticket: @ticket, target_project: @target_project,
                                            current_user: @current_user)
      end

      def same_project?
        @target_project.present? && @target_project.id == @ticket.project_id
      end

      # The target must exist in the ticket's own organisation AND inside the
      # token's reach; anything else is "not found" to the caller. A malformed
      # id is refused before PostgreSQL sees it: an invalid uuid casts to NULL
      # and would silently query the wrong rows.
      def resolve_target
        return nil unless Lalabase::Uuid.valid?(@target_project_id)

        project = ::Project.find_by(id: @target_project_id)
        return nil if project.nil?
        return nil unless project.organisation_id == @ticket.organisation_id
        return nil if @reach && !@reach.project?(project)

        project
      end
    end
  end
end
