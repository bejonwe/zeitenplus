# frozen_string_literal: true

module LalabasePlus
  # The project shape GET /api/v1/projects returns, for the plus write answers.
  # The core reader keeps its row builder private (PersonalAccessTokens::
  # ReachListing), so the shape is repeated here and pinned against the core
  # response in spec/requests/api/plus/projects_spec.rb: a field upstream adds,
  # renames or drops fails that spec instead of drifting silently.
  module ProjectPayload
    def self.call(project)
      {
        id: project.id,
        name: project.name,
        description: project.description,
        archived: project.archived_at.present?,
        meeting_inbox: project.meeting_inbox?,
        organisation: {
          id: project.organisation_id,
          name: project.organisation&.name
        },
        created_at: project.created_at.iso8601,
        updated_at: project.updated_at.iso8601
      }
    end
  end
end
