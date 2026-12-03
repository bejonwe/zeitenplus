# frozen_string_literal: true

module LalabasePlus
  module ExternalRefs
    # Records the external identifiers a caller sends with a comment (or, later,
    # with a ticket). A value that already exists in the organisation is a
    # NO-OP: a re-delivered mail must not write a second row, and the unique
    # index is the final guard against two requests racing.
    #
    # The shape is checked here, before anything is written, so a malformed ref
    # rolls the caller's transaction back instead of leaving a half-written
    # comment.
    class Record
      class Invalid < StandardError
        attr_reader :code, :entry

        def initialize(code, entry = nil)
          @code = code
          @entry = entry
          super("external ref #{code}")
        end
      end

      def self.call(record:, refs:)
        new(record: record, refs: refs).call
      end

      def initialize(record:, refs:)
        @record = record
        @refs = refs
      end

      # @return [Array<LalabasePlus::ExternalRef>] the existing or new rows
      def call
        Array(@refs).map { |entry| record_one(entry) }
      end

      private

      def record_one(entry)
        kind = read(entry, :kind)
        value = read(entry, :value)

        raise Invalid, :kind_required if kind.blank?
        raise Invalid, :value_required if value.blank?
        raise Invalid, :kind_too_long if kind.length > 64
        raise Invalid, :value_too_long if value.length > ExternalRef::MAX_VALUE_LENGTH

        ExternalRef.find_by(organisation_id: @record.organisation_id, kind: kind, value: value) ||
          ExternalRef.create!(organisation: @record.organisation, record: @record, kind: kind, value: value)
      rescue ActiveRecord::RecordNotUnique
        ExternalRef.find_by!(organisation_id: @record.organisation_id, kind: kind, value: value)
      end

      def read(entry, key)
        return nil unless entry.respond_to?(:[])

        entry[key].to_s.strip.presence
      end
    end
  end
end
