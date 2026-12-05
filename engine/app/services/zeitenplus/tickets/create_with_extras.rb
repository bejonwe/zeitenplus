# frozen_string_literal: true

module Zeitenplus
  module Tickets
    # The one rule of a ticket created through plus REST and MCP+ with extras
    # (R7): the core create fields plus parent_id, assignees, the initial status
    # and tags.
    #
    # The ticket itself is written by Actors::SaveTicket, the core seam the web
    # form and POST /api/v1/projects/:id/tickets use, with the core's own params:
    # the status travels in custom_attributes as the web create does, the
    # assignees through SaveTicket's own assignment sync, and parent_id directly
    # to SaveTicket after UUID and reach validation. Tags are written by
    # TagChange (the rule of POST /api/plus/v1/tickets/:id/tags) inside the SAME
    # transaction. Any refusal or failure rolls the whole transaction back, so
    # nothing of a refused create stays behind.
    #
    # Validation is the core's, never a copy:
    #   * parent_id: Lalabase::Uuid checks the UUID format and
    #     Tickets::ReadableForToken ensures the parent lives in this project
    #     inside the caller's read rights and token reach (refusing foreign,
    #     unreachable, and missing parents identically with no existence leak),
    #   * status: Tickets::Change parses the text, then the bulk catalogue's
    #     SetSelect validator checks the project's allowed options,
    #   * assignees: Tickets::Change parses the list (UUIDs or "me", at most 50)
    #     and Ticket#assignable_user_ids answers whether a person may be assigned,
    #   * tags: TagChange parses the names (Tag.name_problem and normalisation).
    #
    # Entry point: call
    class CreateWithExtras
      # What a call came to. `failure` is one of :parent_invalid,
      # :parent_not_found, :parent_mismatch, :status_not_allowed, :assignee_not_allowed,
      # :tag_invalid, :external_ref_invalid or :create_failed (the core actor's
      # own refusal, kept in `actor_result`). The surfaces word it themselves.
      Outcome = Struct.new(:ticket, :failure, :messages, :actor_result, :deduplicated, keyword_init: true) do
        def success?
          !ticket.nil?
        end

        # A replayed external id (a re-delivered mail) answered with the ticket
        # that already carries it; nothing was written.
        def deduplicated?
          deduplicated == true
        end
      end

      def self.call(project:, actor:, params:, token:)
        new(project: project, actor: actor, params: params, token: token).call
      end

      # id, number, title, status, parent_id, assignees and tags: the summary
      # both surfaces answer with. Assignee names come from the core serializer,
      # so the order and shape are the ticket views'.
      def self.payload(ticket, current_user:)
        summary = ::Tickets::Serializer.new(current_user: current_user).summary(ticket)
        {
          id: summary[:id],
          number: summary[:number],
          title: summary[:title],
          status: summary[:status],
          parent_id: summary[:parent_id],
          assignees: summary[:assignees],
          tags: ticket.tag_list.sort
        }
      end

      def initialize(project:, actor:, params:, token:)
        @project = project
        @actor = actor
        @params = (params || {}).to_h.symbolize_keys
        @token = token
        @failure = nil
        @messages = []
        @external_refs = normalized_refs
      end

      # The parent is checked before the replay lookup, so a replayed external
      # ref never answers a malformed, foreign or missing parent_id with success,
      # and a replay asking for another parent than the stored ticket has is
      # refused rather than answered with a ticket the caller did not ask for.
      def call
        parent_id = validated_parent_id
        return refused if @failure

        existing = deduplicated_ticket
        return replayed(existing, parent_id) if existing

        custom_attributes = custom_attribute_input
        status = validated_status(status_input(custom_attributes))
        return refused if @failure

        assignees = validated_assignees
        return refused if @failure

        @tag_change = ::Zeitenplus::Tickets::TagChange.parse(add: @params[:tags])
        if @tag_change.refused?
          refuse(:tag_invalid, [@tag_change.message])
          return refused
        end

        custom_attributes['status'] = status if status

        create(custom_attributes, assignees, parent_id)
      end

      private

      # nil when absent/blank (top-level ticket), else the canonical dashed UUID
      # of a readable parent ticket in the same project. Missing, unreadable,
      # out-of-reach, foreign-project, and foreign-org parents all refuse with
      # :parent_not_found so existence never leaks across projects or tenants.
      def validated_parent_id
        raw = @params[:parent_id]
        return nil if raw.nil?

        unless raw.is_a?(String)
          refuse(:parent_invalid, [message_for(:parent_invalid)])
          return nil
        end

        stripped = raw.strip
        return nil if stripped.empty?

        unless ::Lalabase::Uuid.valid?(stripped)
          refuse(:parent_invalid, [message_for(:parent_invalid)])
          return nil
        end

        normalized = ::Lalabase::Uuid.dashed(stripped)
        readable = ActsAsTenant.with_tenant(@project.organisation) do
          ::Tickets::ReadableForToken.call(
            user: @actor,
            organisation: @project.organisation,
            relation: @project.tickets.where(id: normalized),
            token: @token
          ).exists?
        end
        return normalized if readable

        refuse(:parent_not_found, [message_for(:parent_not_found)])
        nil
      end

      # The explicit `status` wins over one inside custom_attributes (the core
      # create's own field), so a client cannot send two different values.
      def status_input(custom_attributes)
        return @params[:status] unless @params[:status].nil?

        custom_attributes['status']
      end

      # nil when absent, else the trimmed key after the core validators accepted
      # it. A refused status leaves @failure set.
      def validated_status(raw)
        return nil if raw.nil?

        change = ::Tickets::Change.parse({ status: raw }, actor: @actor)
        if change.refused?
          refuse(:status_not_allowed, [message_for(:status_not_allowed)])
          return nil
        end

        status = raw.strip
        catalogue = ::Tickets::BulkFields.for(project: @project, user: @actor)
        validated = ::Tickets::Changes.build([{ 'field' => 'status', 'value' => status }],
                                             catalogue: catalogue).first
        unless validated.is_a?(::Tickets::Changes::SetSelect)
          refuse(:status_not_allowed, [message_for(:status_not_allowed)])
          return nil
        end

        status
      rescue ::Tickets::Changes::Invalid
        refuse(:status_not_allowed, [message_for(:status_not_allowed)])
        nil
      end

      # The list as Tickets::Change reads it ("me" resolved, UUIDs in one
      # spelling), then checked against the same assignability rule the assignment
      # sync applies.
      def validated_assignees
        raw = @params[:assignee_ids]
        return [] if raw.nil? || raw == []

        change = ::Tickets::Change.parse({ add_assignee_ids: raw }, actor: @actor)
        if change.refused?
          refuse(:assignee_not_allowed, [message_for(:assignee_not_allowed)])
          return []
        end

        ids = raw.map do |id|
          id = id.strip
          id == ::Tickets::Change::ME ? @actor.id.to_s : ::Lalabase::Uuid.dashed(id)
        end.uniq

        ticket = @project.tickets.build
        assignable = ticket.assignable_user_ids(ids).map(&:to_s)
        if (ids - assignable).any?
          refuse(:assignee_not_allowed, [message_for(:assignee_not_allowed)])
          return []
        end

        ids
      end

      # A ticket that already carries one of the refs is the answer: a
      # re-delivered mail creates nothing, and a ref stored on a comment answers
      # with that comment's ticket. The organisation bound is the project's.
      def deduplicated_ticket
        @external_refs.each do |entry|
          ref = Zeitenplus::ExternalRef.find_by(organisation_id: @project.organisation_id,
                                                kind: entry[:kind], value: entry[:value])
          next if ref.nil?

          return ref.record if ref.record.is_a?(::Ticket) && ref.record.project_id == @project.id
          return ref.record.ticket if ref.record.respond_to?(:ticket) && ref.record.ticket&.project_id == @project.id
        end
        nil
      end

      # A requested parent must be the one the replayed ticket already has;
      # without a parent_id the stored ticket is the answer as before.
      def replayed(existing, parent_id)
        if parent_id && existing.parent_id.to_s != parent_id
          refuse(:parent_mismatch, [message_for(:parent_mismatch)])
          return refused
        end

        Outcome.new(ticket: existing, deduplicated: true)
      end

      # [{kind:, value:}] from string or symbol keys; nil/absent is no ref.
      def normalized_refs
        raw = @params[:external_refs]
        return [] if raw.nil?
        return [{ kind: :invalid, value: nil }] unless raw.is_a?(Array)

        raw.map do |entry|
          next { kind: nil, value: nil } unless entry.respond_to?(:to_h)

          attrs = entry.respond_to?(:to_unsafe_h) ? entry.to_unsafe_h : entry.to_h
          attrs.to_h.symbolize_keys.slice(:kind, :value)
        end
      end

      def custom_attribute_input
        value = @params[:custom_attributes]
        value = value.to_unsafe_h if value.respond_to?(:to_unsafe_h)
        (value || {}).to_h.stringify_keys
      end

      def create(custom_attributes, assignees, parent_id)
        result = nil
        Current.set(user: @actor) do
          ActiveRecord::Base.transaction do
            result = ::Actors::SaveTicket.call(project: @project,
                                               params: save_params(custom_attributes, assignees, parent_id),
                                               current_user: @actor)
            raise ActiveRecord::Rollback unless result.success?

            @tag_change.write(ticket: result.resource, actor: @actor)
            Zeitenplus::ExternalRefs::Record.call(record: result.resource, refs: @external_refs) if @external_refs.any?
          end
        end

        return Outcome.new(failure: :create_failed, messages: result.errors, actor_result: result) unless result.success?

        Outcome.new(ticket: result.resource)
      rescue ActiveRecord::RecordInvalid => e
        Outcome.new(failure: :create_failed, messages: e.record.errors.full_messages)
      rescue Zeitenplus::ExternalRefs::Record::Invalid => e
        Outcome.new(failure: :external_ref_invalid, messages: [I18n.t("zeitenplus.errors.#{e.code}")])
      end

      def save_params(custom_attributes, assignees, parent_id)
        params = {
          title: @params[:title],
          summary: @params[:summary],
          ticket_type: @params[:ticket_type].to_s.strip.presence || 'support',
          custom_attributes: custom_attributes
        }
        params[:content] = @params[:description] if @params[:description].present?
        params[:parent_id] = parent_id if parent_id.present?
        params[:assignee_ids] = assignees if assignees.any?
        params
      end

      def refuse(failure, messages)
        @failure = failure
        @messages = messages
        nil
      end

      def refused
        Outcome.new(failure: @failure, messages: @messages)
      end

      def message_for(failure)
        I18n.t("zeitenplus.tickets.create_with_extras.#{failure}")
      end
    end
  end
end
