# frozen_string_literal: true

module Zeitenplus
  module TimeSessions
    # Puts time entries into the Abrechnung (TimeSessionGroup) of one invoice
    # number and marks it billed. Shared by POST /api/plus/v1/time_sessions/bill
    # and the MCP+ tool bill_time_sessions: one rule, two surfaces, one answer.
    #
    # Written for the sync that copies the "Abgerechnet" column of the
    # Arbeitszeit sheets back into Lalabase. The invoice number is the key, the
    # whole call is all-or-nothing, and running the same call again is a
    # success that writes nothing (`already_billed`).
    #
    # The write is the web's, through the core actors:
    #   * Actors::CreateGroupAndAssignTimeSessions (a new Abrechnung) or
    #     Actors::AssignTimeSessionsToGroup (an unbilled one) — both write through
    #     TimeSessionGroupAssigner and its two-sided billed guard;
    #   * Actors::UpdateTimeSessionGroupBilling with billed: true —
    #     TimeSessionGroupBillingService.mark_as_billed sets billed, billed_at and
    #     invoice_number on the Abrechnung and on its entries.
    # They join ONE outer transaction. A nested actor's failure Result does not
    # roll that transaction back (core plan §9.8-2), so a failed Result raises
    # Failed and the whole call rolls back.
    #
    # Rights mirror the web and are asked through the caller's `authorize`
    # callable (REST: the controller's Pundit `authorize`; MCP:
    # Tools::Base.authorize!), so each surface's own tripwire is armed:
    #   * TimeSessionPolicy#index? — the right to use the time list;
    #   * policy_scope(TimeSession) — an entry the actor cannot see answers
    #     sessions_not_found, exactly like one outside the token's reach;
    #   * the gate of Organisations::TimeSessionsController#bulk_assign_group —
    #     a non-admin bills only their own entries;
    #   * TimeSessionGroupPolicy#mark_as_billed? (create? on the class when the
    #     Abrechnung is new) — Admin or Finance.
    # A denial raises Pundit::NotAuthorizedError, which both surfaces already
    # answer with their rights answer (403 forbidden / "Not authorized.").
    #
    # Refusal texts never repeat a caller value; counts only.
    class Billing
      MAX_SESSIONS = 500
      INVOICE_NUMBER_MAX = 64
      NAME_MAX = 255
      PLAIN_DATE = /\A\d{4}-\d{2}-\d{2}\z/
      # Inside an invoice number: no whitespace (Unicode included) and no control
      # character. Inside a billing name: no control character (incl. NUL).
      INVOICE_NUMBER_FORBIDDEN = /[[:space:][:cntrl:]]/
      NAME_FORBIDDEN = /[[:cntrl:]]/

      # The caller arguments, the same on both surfaces.
      INPUT_KEYS = %i[invoice_number time_session_ids name billed_on dry_run move_from_other_groups].freeze

      # Every coded answer that is not a success. sessions_not_found is the
      # not-found class (404 / not_found), internal_error a failure without
      # text; every other one is a refusal (422 / refused) with its own reason.
      REFUSALS = %i[invalid_invoice_number invalid_time_session_ids invalid_name invalid_billed_on
                    invalid_flag sessions_not_found mixed_organisations sessions_billed
                    sessions_in_other_group invoice_already_billed group_outside_reach
                    concurrent_change].freeze

      # Refusals whose text names how many entries are affected.
      COUNTED = %i[sessions_not_found sessions_billed sessions_in_other_group].freeze

      ACTIONS = %w[created_and_billed assigned_and_billed already_billed
                   would_create_and_bill would_assign_and_bill].freeze

      # The actor failure codes that mean "something changed between the checks
      # and the write": the Abrechnung was billed meanwhile (group_billed), an
      # entry was billed meanwhile (sessions_billed), the invoice number was taken
      # meanwhile (validation_failed on its uniqueness), or a stale row.
      CONCURRENT_ACTOR_CODES = %i[group_billed sessions_billed validation_failed stale_object].freeze

      # `affected` is the number of entries a counted refusal names.
      Outcome = Struct.new(:refusal, :affected, :payload, keyword_init: true) do
        def success?
          refusal.nil?
        end

        def message
          Billing.refusal_text(refusal, count: affected)
        end
      end

      Input = Struct.new(:invoice_number, :ids, :name, :billed_on, :dry_run, :move, keyword_init: true)

      # What the locked part decided; turned into the answer after the commit.
      Decision = Struct.new(:action, :group, :other_ids, keyword_init: true)

      # Raised inside the transaction when a core actor answers with a failure.
      class Failed < StandardError
        attr_reader :code, :step, :existing_group_id

        def initialize(code, step: nil, existing_group_id: nil)
          @code = code
          @step = step
          @existing_group_id = existing_group_id
          super("billing write failed: #{code}")
        end
      end

      # @param actor [User] the token's user
      # @param reach [PersonalAccessToken::Reach] the token's reach
      # @param authorize [#call] (record, query) -> raises Pundit::NotAuthorizedError
      #   when the actor may not; marks the surface's authorization tripwire
      # @return [Outcome]
      def self.call(actor:, reach:, authorize:, **input)
        new(actor: actor, reach: reach, authorize: authorize, **input).call
      end

      def self.refusal_text(refusal, count: nil)
        key = "zeitenplus.time_sessions.billing.#{refusal}"
        COUNTED.include?(refusal) ? I18n.t(key, count: count.to_i) : I18n.t(key)
      end

      def initialize(actor:, reach:, authorize:, **input)
        @actor = actor
        @reach = reach
        @authorize = authorize
        @raw = input.slice(*INPUT_KEYS)
      end

      def call
        input = parse
        return input if input.is_a?(Outcome)

        found = rows_in_reach(input.ids)
        return refuse(:sessions_not_found, count: input.ids.size - found.size) if found.size < input.ids.size

        organisation_ids = found.map { |row| row[1] }.uniq
        return refuse(:mixed_organisations) if organisation_ids.size > 1

        organisation = ActsAsTenant.without_tenant { ::Organisation.find(organisation_ids.first) }
        as_actor_in(organisation) { decide_and_answer(organisation, input) }
      end

      private

      # --- input -------------------------------------------------------------

      def parse
        invoice_number = parse_invoice_number(@raw[:invoice_number])
        return refuse(:invalid_invoice_number) if invoice_number.nil?

        ids = parse_ids(@raw[:time_session_ids])
        return refuse(:invalid_time_session_ids) if ids.nil?

        name = parse_name(@raw[:name], invoice_number)
        return refuse(:invalid_name) if name.nil?

        billed_on = parse_billed_on(@raw[:billed_on])
        return refuse(:invalid_billed_on) if billed_on.nil?

        dry_run = parse_flag(@raw[:dry_run])
        move = parse_flag(@raw[:move_from_other_groups])
        return refuse(:invalid_flag) if dry_run.nil? || move.nil?

        Input.new(invoice_number: invoice_number, ids: ids, name: name, billed_on: billed_on,
                  dry_run: dry_run, move: move)
      end

      def parse_invoice_number(raw)
        return nil unless raw.is_a?(String) && raw.valid_encoding?

        value = raw.strip
        return nil unless value.length.between?(1, INVOICE_NUMBER_MAX)
        return nil if value.match?(INVOICE_NUMBER_FORBIDDEN)

        value
      end

      # 1..MAX_SESSIONS distinct UUIDs, in the caller's order (the answer keeps it).
      def parse_ids(raw)
        return nil unless raw.is_a?(Array) && raw.size.between?(1, MAX_SESSIONS)

        ids = raw.map { |id| id.is_a?(String) && id.valid_encoding? ? ::Lalabase::Uuid.dashed(id) : nil }
        return nil if ids.any?(&:nil?)
        return nil unless ids.uniq.size == ids.size

        ids
      end

      # Absent or blank: the invoice number names the Abrechnung.
      def parse_name(raw, invoice_number)
        return invoice_number if raw.nil?
        return nil unless raw.is_a?(String) && raw.valid_encoding?

        value = raw.strip
        return invoice_number if value.empty?
        return nil if value.match?(NAME_FORBIDDEN)

        value.length <= NAME_MAX ? value : nil
      end

      # Absent or blank: today. Lalabase keeps no organisation time zone; "today"
      # follows the rule booking dates follow (TimeSessions::Booking): the
      # actor's profile zone, else the application's.
      def parse_billed_on(raw)
        return @actor.time_zone.today if raw.nil?
        return nil unless raw.is_a?(String) && raw.valid_encoding?

        value = raw.strip
        return @actor.time_zone.today if value.empty?
        # The four-digit check and positive-year check come first: Date.iso8601
        # alone accepts years the database cannot store (including year 0000).
        return nil unless value.match?(PLAIN_DATE)

        date = Date.iso8601(value)
        date.year.positive? ? date : nil
      rescue Date::Error
        nil
      end

      def parse_flag(raw)
        case raw
        when nil, false, 'false' then false
        when true, 'true' then true
        end
      end

      # --- finding -------------------------------------------------------------

      # [id, organisation_id, project_id] of every requested entry inside the
      # token's reach. Without a tenant (a token may reach several
      # organisations); soft-deleted entries stay hidden by the model's default
      # scope, so they count as not found.
      def rows_in_reach(ids)
        return [] if @reach.nil?

        rows = ActsAsTenant.without_tenant do
          ::TimeSession.where(id: ids).pluck(:id, :organisation_id, :project_id)
        end
        rows.select { |_id, organisation_id, project_id| @reach.project_id?(organisation_id, project_id) }
      end

      # The organisation's tenant for every read and write, and the actor as the
      # activity author until AFTER the outer commit: the core actors restore
      # Current.user when they return, but Trackable writes its activities in the
      # commit callbacks, which run when this object's transaction commits.
      def as_actor_in(organisation, &block)
        previous = Current.user
        Current.user = @actor
        ActsAsTenant.with_tenant(organisation, &block)
      ensure
        Current.user = previous
      end

      # --- deciding and writing ----------------------------------------------

      def decide_and_answer(organisation, input)
        decision = ::ActiveRecord::Base.transaction do
          lock_invoice_number(organisation, input.invoice_number) unless input.dry_run
          decide_and_write(organisation, input)
        end
        return decision if decision.is_a?(Outcome)

        answer(organisation, decision, input)
      rescue Failed => e
        failure_for(e, input)
      rescue ::ActiveRecord::RecordNotUnique
        # Two writers took the same invoice number at once; the unique index
        # (organisation_id, invoice_number) refused the second.
        refuse(:concurrent_change)
      end

      # Runs inside the transaction. Returns a Decision or a refusal Outcome.
      #
      # On a write, the existing Abrechnung (if any) and then the requested
      # entries are locked FOR UPDATE in canonical id order BEFORE state_refusal.
      # That matches TimeSessionGroupBillingService.mark_as_billed's lock order
      # and serialises concurrent calls billing overlapping entries under
      # DIFFERENT invoice numbers (whose advisory locks do not collide), so an
      # entry billed by one writer is seen as billed by the second instead of
      # being silently re-assigned under READ COMMITTED.
      def decide_and_write(organisation, input)
        @authorize.call(::TimeSession, :index?)

        group = load_group(input)
        sessions = load_sessions(input)
        return refuse(:sessions_not_found, count: input.ids.size - sessions.size) if sessions.size < input.ids.size

        guard_own_sessions!(organisation, sessions)
        group ? @authorize.call(group, :mark_as_billed?) : @authorize.call(::TimeSessionGroup, :create?)

        refusal = state_refusal(group, sessions, input)
        return refusal if refusal
        return Decision.new(action: 'already_billed', group: group, other_ids: []) if group&.billed?

        other_ids = check_existing_group_entries!(organisation, group, input)
        return other_ids if other_ids.is_a?(Outcome)

        return Decision.new(action: group ? 'would_assign_and_bill' : 'would_create_and_bill', group: group, other_ids: other_ids) if input.dry_run

        action = group ? 'assigned_and_billed' : 'created_and_billed'
        Decision.new(action: action, group: write!(organisation, group, input), other_ids: other_ids)
      end

      def load_group(input)
        scope = ::TimeSessionGroup.where(invoice_number: input.invoice_number)
        scope = scope.lock unless input.dry_run
        scope.first
      end

      # One query for visibility + lock + group preload. `.preload` always uses a
      # separate SELECT (never a LEFT OUTER JOIN), so FOR UPDATE stays valid on
      # PostgreSQL.
      def load_sessions(input)
        scope = ::Pundit.policy_scope!(@actor, ::TimeSession).where(id: input.ids)
        scope = scope.order(:id).lock unless input.dry_run
        scope.preload(:time_session_group).to_a
      end

      # An unbilled Abrechnung's existing entries are billed along with the
      # requested ones. Every such entry must lie inside the token's reach and
      # pass the same visibility and ownership rules as the requested entries, or
      # the call would bill (and disclose) entries the caller may not touch.
      def check_existing_group_entries!(organisation, group, input)
        return [] if group.nil?

        rows = group.time_sessions.where.not(id: input.ids).order(:id).pluck(:id, :project_id, :creator_id)
        return [] if rows.empty?

        return refuse(:group_outside_reach) unless rows.all? { |_id, project_id, _creator_id| @reach.project_id?(organisation.id, project_id) }

        other_ids = rows.map(&:first)
        unless @actor.account_admin_in?(organisation)
          visible_count = ::Pundit.policy_scope!(@actor, ::TimeSession).where(id: other_ids).count
          all_own = rows.all? { |_id, _project_id, creator_id| creator_id == @actor.id }
          raise ::Pundit::NotAuthorizedError, 'only own time entries may be billed' if visible_count < other_ids.size || !all_own
        end

        other_ids
      end

      # The bulk_assign_group gate: admins bill every visible entry, everybody
      # else only their own.
      def guard_own_sessions!(organisation, sessions)
        return if @actor.account_admin_in?(organisation)
        return if sessions.all? { |session| session.creator_id == @actor.id }

        raise ::Pundit::NotAuthorizedError, 'only own time entries may be billed'
      end

      # Rules 4 (billed Abrechnung), 5 (billed elsewhere) and 6 (in another
      # unbilled Abrechnung), in that order of precedence: an entry billed
      # under another invoice is named as such before the Abrechnung's state.
      def state_refusal(group, sessions, input)
        billed_elsewhere = sessions.count { |session| billed_elsewhere?(session, group) }
        return refuse(:sessions_billed, count: billed_elsewhere) if billed_elsewhere.positive?

        if group&.billed?
          return nil if sessions.all? { |session| session.time_session_group_id == group.id }

          return refuse(:invoice_already_billed)
        end

        elsewhere = sessions.count { |session| in_other_group?(session, group) }
        return refuse(:sessions_in_other_group, count: elsewhere) if elsewhere.positive? && !input.move

        nil
      end

      # Billed itself or hanging in a billed Abrechnung, unless that Abrechnung
      # is this invoice's billed one (the idempotent re-run).
      def billed_elsewhere?(session, group)
        return false if group&.billed? && session.time_session_group_id == group.id

        session.billed? || session.time_session_group&.billed? || false
      end

      def in_other_group?(session, group)
        session.time_session_group_id.present? && session.time_session_group_id != group&.id
      end

      # One writer per organisation and invoice number at a time, until the
      # transaction ends: a second sync of the same invoice waits and then reads
      # what the first one stored (already_billed) instead of racing it.
      def lock_invoice_number(organisation, invoice_number)
        ::ActiveRecord::Base.connection.select_value(
          "SELECT 1 FROM pg_advisory_xact_lock(hashtextextended('zeitenplus_billing:' || $1, 0))",
          'Zeiten+ billing lock', ["#{organisation.id}:#{invoice_number}"]
        )
      end

      def write!(organisation, group, input)
        relation = ::TimeSession.where(id: input.ids)
        assigned = if group
                     ::Actors::AssignTimeSessionsToGroup.call(sessions: relation, group: group, current_user: @actor)
                   else
                     ::Actors::CreateGroupAndAssignTimeSessions.call(
                       sessions: relation, name: input.name, organisation: organisation, current_user: @actor
                     )
                   end
        raise Failed, assigned.code unless assigned.success?

        billed = ::Actors::UpdateTimeSessionGroupBilling.call(
          group: assigned.resource,
          params: { billed: true, invoice_number: input.invoice_number, billed_at: input.billed_on },
          current_user: @actor
        )
        raise Failed.new(billed.code, step: :bill, existing_group_id: group&.id) unless billed.success?

        assigned.resource
      end

      # In production, Actors::BaseActor catches ActiveRecord::RecordNotUnique as
      # :internal_error instead of re-raising (config.x.actors.reraise_unexpected
      # is false). After the rolled-back transaction, check whether another writer
      # (e.g. the web UI) claimed the invoice number and report concurrent_change.
      def failure_for(error, input)
        return refuse(:concurrent_change) if CONCURRENT_ACTOR_CODES.include?(error.code)
        return refuse(:concurrent_change) if error.code == :internal_error && invoice_number_taken?(error, input)

        Outcome.new(refusal: :internal_error)
      end

      def invoice_number_taken?(error, input)
        return false unless error.step == :bill

        scope = ::TimeSessionGroup.where(invoice_number: input.invoice_number)
        scope = scope.where.not(id: error.existing_group_id) if error.existing_group_id
        scope.exists?
      end

      # --- answer ---------------------------------------------------------------

      def answer(organisation, decision, input)
        rows = rows_for(input.ids)
        return refuse(:concurrent_change) if rows.nil?

        Outcome.new(payload: {
                      action: decision.action,
                      dry_run: input.dry_run,
                      billing: billing_payload(organisation, decision, input),
                      other_session_ids: decision.other_ids,
                      time_sessions: rows
                    })
      end

      # After a write (or for already_billed) the Abrechnung as stored; on a dry
      # run the Abrechnung as the write would leave it.
      def billing_payload(organisation, decision, input)
        group = decision.group
        return stored_billing(group.reload, organisation) if %w[created_and_billed assigned_and_billed already_billed].include?(decision.action)

        covered = input.ids + decision.other_ids
        {
          id: group&.id,
          name: group ? group.name : input.name,
          invoice_number: input.invoice_number,
          billed: true,
          billed_at: input.billed_on.iso8601,
          time_session_count: covered.size,
          total_minutes: ::TimeSession.where(id: covered).sum(:duration)
        }
      end

      def stored_billing(group, organisation)
        count, minutes = accessible_sessions(group.time_sessions, organisation)
                         .pick(Arel.sql('COUNT(*), COALESCE(SUM(duration), 0)'))
        {
          id: group.id,
          name: group.name,
          invoice_number: group.invoice_number,
          billed: group.billed?,
          billed_at: group.billed_at&.to_date&.iso8601,
          time_session_count: count.to_i,
          total_minutes: minutes.to_i
        }
      end

      # Restricts a group's entry relation to what both the actor's policy scope
      # and the token's project reach allow (mirrors Organisations::TimeSessionGroupsController).
      def accessible_sessions(relation, organisation)
        scoped = ::Pundit.policy_scope!(@actor, relation)
        project_ids = @reach&.project_ids_for(organisation.id)
        project_ids.nil? ? scoped : scoped.where(project_id: project_ids)
      end

      # One Zeiten+ row per requested id, in the caller's order, read after the
      # commit (or as they stand on a dry run). Everything the serializer reads
      # is preloaded (it reads tags under each row's organisation): a fixed
      # number of statements for 1 or 500 entries. Returns nil if an entry
      # disappeared concurrently (e.g. soft-deleted during an unlocked dry run).
      def rows_for(ids)
        sessions = ::TimeSession.where(id: ids)
                                .includes(:organisation, :creator, :tags, :plus_time_session_span)
                                .index_by(&:id)
        return nil if sessions.size < ids.size

        ids.map { |id| Serializer.row(sessions.fetch(id)) }
      end

      def refuse(refusal, count: nil)
        Outcome.new(refusal: refusal, affected: count)
      end
    end
  end
end
