# frozen_string_literal: true

module LalabasePlus
  module Actors
    # Shared refusal vocabulary of the two project writes (R2). A rejected save is
    # answered with a code, never with a model message: the API and MCP+ both render
    # the code, and the text comes from lalabase_plus.projects.* in the token
    # owner's language.
    class ProjectWrite < ::Actors::BaseActor
      REFUSAL_CODES = %i[name_taken name_invalid].freeze

      private

      # Raises the ActorError a caller maps to a coded refusal. Only the name is
      # written here, so any other validation failure (which the model does not
      # have today) still reads as an invalid name rather than leaking its text.
      def refuse_invalid!(project)
        code = name_taken?(project) ? :name_taken : :name_invalid
        raise ::Actors::ActorError.new(I18n.t("lalabase_plus.projects.#{code}"), code: code)
      end

      def name_taken?(project)
        project.errors.details.fetch(:name, []).any? { |detail| detail[:error] == :taken }
      end
    end
  end
end
