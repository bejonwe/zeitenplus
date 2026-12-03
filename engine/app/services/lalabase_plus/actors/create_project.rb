# frozen_string_literal: true

module LalabasePlus
  module Actors
    # R2: creates a project exactly as Organisations::ProjectsController#create
    # does — save, then (when asked) Projects::DefaultAttributeService and
    # Projects::DefaultSmartFolderService — in ONE transaction. The web controller
    # is upstream code and stays untouched; spec/requests/api/plus/projects_spec.rb
    # compares the two results (attribute definitions and smart folders) so they
    # cannot drift.
    #
    # The caller has authorized ProjectPolicy#create? already. This actor writes
    # and checks no rights.
    class CreateProject < ProjectWrite
      def initialize(organisation:, current_user:, name:, description: nil, create_default_attributes: true)
        super()
        @organisation = organisation
        @current_user = current_user
        @name = name
        @description = description
        @create_default_attributes = create_default_attributes
      end

      def perform
        ActsAsTenant.with_tenant(organisation) do
          @project = organisation.projects.new(name: @name, description: @description)
          refuse_invalid!(@project) unless @project.save

          create_defaults if @create_default_attributes
        end
      end

      def record
        @project
      end

      private

      attr_reader :organisation, :current_user

      # Exactly the two service calls of the web create, in its order. Both are
      # idempotent, so a retry inside the same transaction adds nothing twice.
      def create_defaults
        Projects::DefaultAttributeService.new(@project).call
        Projects::DefaultSmartFolderService.new(@project).call(current_user)
      end
    end
  end
end
