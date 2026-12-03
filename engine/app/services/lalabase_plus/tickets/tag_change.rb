# frozen_string_literal: true

module LalabasePlus
  module Tickets
    # The one rule of a ticket's tags through plus REST and MCP+: add and/or
    # remove tag names on ONE ticket (R4 §1). Both surfaces call it, so they
    # cannot drift apart.
    #
    # Names are normalised exactly as Taggable normalises them (lowercase,
    # trimmed, blanks dropped, duplicates collapsed: Tag.normalize_name) and the
    # write is Taggable's own `tag_list=`, which is how the web bulk change
    # writes tags too (Tickets::Changes::AddRemoveTags#write). The rows, the
    # tags created on first use and the activities are therefore the web's:
    # the tag write itself records no Activity in core, and neither does this.
    #
    # A name is refused before anything is written when Tag.name_problem names
    # it (:blank, :separator or :too_long: the same rule a new tag name follows
    # in the web bulk change). A name in both lists is added, as the web change
    # lets add win (AddRemoveTags#remove).
    #
    # The write is idempotent by construction: adding a name the ticket already
    # carries and removing one it does not both leave it unchanged. Unlike the
    # web bulk dialog, removing a name is not restricted to the offered tag
    # list; an unknown name is simply nothing to remove.
    #
    # Entry point: parse
    class TagChange
      # Why `parse` turns a change away. Each caller words it for its surface
      # through #message.
      REFUSALS = %i[not_a_list tag_invalid].freeze

      attr_reader :add, :remove, :refusal, :refusal_details

      # `add` and `remove` are lists of names (nil is an empty list). One object
      # per request, read before the caller has found or authorized the ticket:
      # rights stay with the callers.
      def self.parse(add: nil, remove: nil)
        new(add: add, remove: remove)
      end

      # What both surfaces answer after a write. Sorted by name: the database
      # returns tags in no fixed order, and a client diff would flicker.
      def self.payload(ticket)
        {
          id: ticket.id,
          number: ticket.number,
          title: ticket.title,
          tags: ticket.tag_list.sort
        }
      end

      def initialize(add:, remove:)
        @add = []
        @remove = []
        @refusal_details = {}
        @refusal = read_lists(add, remove)
      end

      def refused?
        !@refusal.nil?
      end

      # The refusal in the request's language, never echoing a caller value.
      def message
        case refusal
        when :not_a_list
          I18n.t('lalabase_plus.tickets.tags.not_a_list', list: refusal_details[:list])
        when :tag_invalid
          I18n.t("lalabase_plus.tickets.tags.tag_invalid.#{refusal_details[:problem]}",
                 max: Tag::MAX_NAME_LENGTH)
        end
      end

      # Writes the change on `ticket` and answers it. The caller has found the
      # ticket readable and may write it; this object holds no rights.
      def write(ticket:, actor:)
        raise ArgumentError, "refused tag change: #{@refusal}" if refused?

        Current.set(user: actor) do
          ticket.with_lock do
            ticket.tag_list = (ticket.tag_list | add) - remove
            ticket.tags.reset
          end
        end
        ticket
      end

      private

      def read_lists(add, remove)
        lists = {}
        { add: add, remove: remove }.each do |key, value|
          return refuse(:not_a_list, list: key) unless list?(value)

          lists[key] = normalize(value)
        end

        @add = lists[:add]
        # Add wins, as in the web change (AddRemoveTags#remove).
        @remove = lists[:remove] - @add

        problem = (@add + @remove).filter_map { |name| Tag.name_problem(name) }.first
        refuse(:tag_invalid, problem: problem) if problem
      end

      def list?(value)
        value.nil? || (value.is_a?(Array) && value.all?(String))
      end

      def normalize(names)
        Array(names).map { |name| Tag.normalize_name(name) }.reject(&:blank?).uniq
      end

      def refuse(refusal, **details)
        @refusal_details = details
        refusal
      end
    end
  end
end
