# frozen_string_literal: true

module LalabasePlus
  module Actors
    # Deletes one tag organisation-wide: every tagging goes, then the tag, and an
    # activity records who removed it and how many entries of each kind lost it.
    #
    # The web's Organisations::TagsController#destroy still calls Tag#destroy!
    # directly (switching core is out of scope for a fork step); this actor is the
    # one the plus API and MCP+ use, so the two new surfaces agree and leave an
    # audit row. Tag#destroy would remove the taggings through `dependent:
    # :destroy`; they are removed explicitly first because their count is part of
    # the answer and because the activity is written before the tag is gone.
    #
    # Trackable is the tag itself. Activities have no foreign key to it, so the
    # audit row survives the deletion, and the name is in its parameters.
    class DestroyTag < ::Actors::BaseActor
      ERROR_SCOPE = 'services.actors.destroy_tag'

      attr_reader :counts

      def initialize(tag:, current_user:)
        super()
        @tag = tag
        @current_user = current_user
      end

      def record
        @tag
      end

      def perform
        ActsAsTenant.with_tenant(@tag.organisation) do
          lock_tag!
          @counts = LalabasePlus::Tags::Counts.for(@tag)
          record_activity
          Tagging.where(tag_id: @tag.id).delete_all
          @tag.destroy!
        end
      rescue ActiveRecord::RecordNotFound
        raise ActorError.new(I18n.t("#{ERROR_SCOPE}.not_found"), code: :not_found)
      end

      private

      attr_reader :current_user

      def lock_tag!
        @tag.lock!
      end

      def record_activity
        Activity.create!(
          organisation: @tag.organisation,
          actor: current_user,
          trackable: @tag,
          action: 'deleted',
          parameters: { 'tag_name' => @tag.name, 'counts' => @counts },
          skip_notifications: true
        )
      end
    end
  end
end
