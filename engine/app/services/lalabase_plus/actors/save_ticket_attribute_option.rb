# frozen_string_literal: true

module LalabasePlus
  module Actors
    # Adds or updates ONE option of a select/multiselect ticket attribute
    # definition (R3). This is the plus counterpart of the web form's save: it
    # writes through the model (so the model's option validations, the
    # SystemFunctions registry check and the jsonb shape stay the single rule)
    # and leaves the rest of the definition alone.
    #
    # Entry point: .call (Actors::BaseActor template), or
    # `Actor.new(...).call` when the caller wants #option / #created?.
    #
    # Upsert semantics: a value that already exists is UPDATED, not duplicated, so
    # repeating the same call (an idempotent retry) writes nothing new.
    #
    # `previous_value` names the option to update when the VALUE key changes. The
    # key may only change while no ticket uses it: tickets store the value, so a
    # rename of a used key would leave dangling statuses behind. Removing an
    # option is merge-only (Actors::MergeTicketAttributeOption); this actor never
    # deletes one.
    class SaveTicketAttributeOption < ::Actors::BaseActor
      FIELD_TYPES = %w[select multiselect].freeze
      LOCALES = %w[de en].freeze
      I18N_SCOPE = 'lalabase_plus.ticket_attribute_options'

      attr_reader :option

      def initialize(attribute_definition:, value:, current_user:, previous_value: nil,
                     labels: nil, label: nil, color: nil, system_functions: nil, position: nil)
        super()
        @attribute_definition = attribute_definition
        @value = value
        @previous_value = previous_value
        @labels = labels
        @label = label
        @color = color
        @system_functions = system_functions
        @position = position
        @current_user = current_user
        @created = false
      end

      def record
        @attribute_definition
      end

      def created?
        @created
      end

      def perform
        validate_field_type!
        value = normalized_value
        index = index_of(@previous_value || value)
        validate_existing! if @previous_value.present? && index.nil?
        validate_rename!(index, value)

        entry = build_entry(index, value)
        @created = index.nil?
        values = reordered(@attribute_definition.allowed_values, index, entry)
        @attribute_definition.update!(options: @attribute_definition.options.merge('allowed_values' => values))
        @option = @attribute_definition.allowed_values.find { |candidate| candidate['value'] == value }
      end

      private

      def validate_field_type!
        return if FIELD_TYPES.include?(@attribute_definition.field_type)

        raise ::Actors::ActorError.new(t(:value_invalid), code: :value_invalid)
      end

      def normalized_value
        return @value.strip if @value.is_a?(String) && @value.strip.present?

        raise ::Actors::ActorError.new(t(:value_invalid), code: :value_invalid)
      end

      def validate_existing!
        raise ::Actors::ActorError.new(t(:value_invalid), code: :value_invalid)
      end

      # Renaming a key is allowed only while no ticket carries it. A different
      # option may also not already use the new key (case-insensitively: the
      # status reader compares downcased values).
      def validate_rename!(index, value)
        raise ::Actors::ActorError.new(t(:option_in_use, value: @previous_value), code: :option_in_use) if @previous_value.present? && @previous_value != value && tickets_using?(@previous_value)

        duplicate = @attribute_definition.allowed_values.each_with_index.any? do |candidate, candidate_index|
          candidate_index != index && candidate['value'].to_s.casecmp?(value)
        end
        return unless duplicate

        raise ::Actors::ActorError.new(t(:value_invalid), code: :value_invalid)
      end

      def build_entry(index, value)
        existing = index ? @attribute_definition.allowed_values[index].dup : {}
        entry = existing.merge('value' => value)
        entry['labels'] = normalized_labels(existing, value)
        entry['color'] = normalized_color(existing)
        apply_system_functions!(entry)
        entry
      end

      def normalized_labels(existing, value)
        provided = provided_labels
        if existing.empty?
          { 'de' => value, 'en' => value }.merge(provided)
        else
          (existing['labels'].is_a?(Hash) ? existing['labels'] : {}).merge(provided)
        end
      end

      def provided_labels
        return normalize_label_hash(@labels) if @labels.is_a?(Hash)
        return { 'de' => @label.to_s.strip, 'en' => @label.to_s.strip } if @label.is_a?(String) && @label.strip.present?

        {}
      end

      def normalize_label_hash(labels)
        labels.to_h.each_with_object({}) do |(locale, text), result|
          key = locale.to_s
          next unless LOCALES.include?(key)

          text = text.to_s.strip
          result[key] = text if text.present?
        end
      end

      # nil keeps an existing colour (and, on a new option, uses the same
      # fallback the web form uses). A supplied colour must be the strict hex
      # shape the model accepts; the web form silently falls back, the API says
      # what was wrong.
      def normalized_color(existing)
        if @color.nil? || @color == ''
          return existing['color'] if existing.key?('color')

          return TicketAttributeDefinition::OPTION_COLOR_FALLBACK
        end

        raise ::Actors::ActorError.new(t(:invalid_color), code: :invalid_color) unless @color.is_a?(String) && @color.match?(TicketAttributeDefinition::OPTION_COLOR_FORMAT)

        @color
      end

      # nil keeps the stored functions; [] removes them (the web form omits the
      # key when none are selected). Every key must come from the registry.
      def apply_system_functions!(entry)
        return if @system_functions.nil?

        raise ::Actors::ActorError.new(t(:invalid_system_function, key: @system_functions), code: :invalid_system_function) unless @system_functions.is_a?(Array)

        keys = @system_functions.map { |key| key.to_s.strip }.reject(&:empty?).uniq
        keys.each do |key|
          next if SystemFunctions::Registry.valid?(key)

          raise ::Actors::ActorError.new(t(:invalid_system_function, key: key), code: :invalid_system_function)
        end

        if keys.empty?
          entry.delete('system_functions')
        else
          entry['system_functions'] = keys
        end
      end

      def reordered(values, index, entry)
        remaining = values.map(&:dup)
        remaining.delete_at(index) if index
        remaining.insert(position(remaining.size, index), entry)
      end

      # 0-based index among the options. Without a requested position an update
      # keeps its place and a new option is appended; a value beyond the list
      # appends too, so the caller cannot punch holes into the order.
      def position(size, index)
        return index || size if @position.nil?

        parsed = Integer(@position, exception: false)
        raise ::Actors::ActorError.new(t(:value_invalid), code: :value_invalid) if parsed.nil?

        parsed.clamp(0, size)
      end

      def index_of(value)
        return nil if value.nil?

        @attribute_definition.allowed_values.index { |candidate| candidate['value'] == value }
      end

      def tickets_using?(value)
        definition = @attribute_definition
        attribute = definition.name
        fragment = definition.field_type == 'multiselect' ? { attribute => [value] } : { attribute => value }

        definition.project.tickets.where('custom_attributes @> ?', fragment.to_json).exists?
      end

      def t(key, **options)
        I18n.t("#{I18N_SCOPE}.#{key}", **options)
      end
    end
  end
end
