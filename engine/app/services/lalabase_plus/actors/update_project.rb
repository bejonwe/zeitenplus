# frozen_string_literal: true

module LalabasePlus
  module Actors
    # R2: changes a project's name and description. Only those two attributes are
    # accepted; archive and delete stay out of scope. The caller has authorized
    # ProjectPolicy#update? and bounded the project by the token's reach.
    class UpdateProject < ProjectWrite
      def initialize(project:, current_user:, attributes:)
        super()
        @project = project
        @current_user = current_user
        @attributes = attributes.slice(:name, :description)
      end

      def perform
        return if attributes.empty?
        return if @project.update(attributes)

        refuse_invalid!(@project)
      end

      def record
        @project
      end

      private

      attr_reader :attributes
    end
  end
end
