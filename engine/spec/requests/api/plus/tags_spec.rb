# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe 'Tag directory and admin writes', type: :request do
  let(:organisation) { create(:organisation) }
  let(:other_organisation) { create(:organisation) }

  let(:user) do
    member = create_plus_actor(organisation: organisation)
    make_plus_admin(user: member, organisation: organisation)
  end

  let(:write_token) { create_plus_token(user: user, organisation: organisation, read_only: false) }
  let(:headers) { plus_auth_headers(write_token) }

  let(:project) { ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation) } }
  let(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: project, organisation: organisation, creator: user)
    end
  end
  let(:note) do
    ActsAsTenant.with_tenant(organisation) do
      create(:note, project: project, organisation: organisation, creator: user, create_embeddings: false)
    end
  end
  let(:document) do
    ActsAsTenant.with_tenant(organisation) do
      create(:document, project: project, organisation: organisation, creator: user)
    end
  end
  let(:time_session) do
    ActsAsTenant.with_tenant(organisation) do
      create(:time_session, project: project, organisation: organisation, creator: user, ticket: ticket,
                            occurred_on: Date.current)
    end
  end

  # One tag on all four taggable kinds the requirement names.
  let!(:tag) do
    ActsAsTenant.with_tenant(organisation) do
      created = create(:tag, organisation: organisation, name: 'kst acme')
      [ticket, note, document, time_session].each do |taggable|
        create(:tagging, tag: created, taggable: taggable)
      end
      created
    end
  end

  after { ActsAsTenant.current_tenant = nil }

  def tags_path(org = organisation)
    "/api/plus/v1/organisations/#{org.id}/tags"
  end

  def grant_admin!(token = write_token)
    LalabasePlus::Permissions.grant_admin!(token)
  end

  def in_org(&block)
    ActsAsTenant.with_tenant(organisation, &block)
  end

  describe 'GET /api/plus/v1/organisations/:organisation_id/tags' do
    it 'lists the tags by name with their usage counts per type' do
      in_org { create(:tag, organisation: organisation, name: 'aaa earlier') }

      get tags_path, headers: headers

      expect(response).to have_http_status(:ok)
      rows = json_body['data']
      expect(rows.map { |row| row['name'] }).to eq(['aaa earlier', 'kst acme'])

      row = rows.last
      expect(row['id']).to eq(tag.id)
      expect(row['usage']).to eq(
        'tickets' => 1, 'time_entries' => 1, 'notes' => 1, 'documents' => 1
      )
      expect(row['uses_count']).to eq(4)
    end

    it 'answers 404 for an organisation the token does not reach' do
      ActsAsTenant.with_tenant(other_organisation) do
        create(:tag, organisation: other_organisation, name: 'foreign')
      end

      get tags_path(other_organisation), headers: headers

      expect(response).to have_http_status(:not_found)
    end

    it 'is a read: a read-only token may list the tags' do
      read_only = create_plus_token(user: user, organisation: organisation, read_only: true)

      get tags_path, headers: plus_auth_headers(read_only)

      expect(response).to have_http_status(:ok)
      expect(json_body['data'].map { |row| row['name'] }).to eq(['kst acme'])
    end
  end

  describe 'admin writes' do
    it 'refuses a write token without the R9 grant with admin_required' do
      patch "#{tags_path}/#{tag.id}", params: { name: 'neu' }, headers: headers, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(json_body['code']).to eq('admin_required')
      expect(tag.reload.name).to eq('kst acme')
    end

    it 'refuses a read-only token even when a grant row exists' do
      read_only = create_plus_token(user: user, organisation: organisation, read_only: true)
      LalabasePlus::TokenPermission.create!(personal_access_token: read_only, admin_writes: true)

      patch "#{tags_path}/#{tag.id}", params: { name: 'neu' }, headers: plus_auth_headers(read_only), as: :json

      expect(response).to have_http_status(:forbidden)
      expect(tag.reload.name).to eq('kst acme')
    end

    it 'refuses an admin grant when the user is no account admin' do
      plain_user = create_plus_actor(organisation: organisation)
      plain_token = create_plus_token(user: plain_user, organisation: organisation, read_only: false)
      LalabasePlus::Permissions.grant_admin!(plain_token)

      patch "#{tags_path}/#{tag.id}", params: { name: 'neu' },
                                      headers: plus_auth_headers(plain_token), as: :json

      expect(response).to have_http_status(:forbidden)
      expect(tag.reload.name).to eq('kst acme')
    end

    context 'with the R9 grant' do
      before { grant_admin! }

      describe 'PATCH /tags/:id' do
        it 'renames the tag through Actors::RenameTag' do
          patch "#{tags_path}/#{tag.id}", params: { name: '  KST ACME NEU ' }, headers: headers, as: :json

          expect(response).to have_http_status(:ok)
          expect(json_body.dig('data', 'name')).to eq('kst acme neu')
          expect(tag.reload.name).to eq('kst acme neu')
        end

        it 'refuses a name another tag already has with name_taken' do
          in_org { create(:tag, organisation: organisation, name: 'kaputt') }

          patch "#{tags_path}/#{tag.id}", params: { name: 'kaputt' }, headers: headers, as: :json

          expect(response).to have_http_status(:unprocessable_content)
          expect(json_body['error']).to eq('name_taken')
          expect(tag.reload.name).to eq('kst acme')
        end

        it 'refuses an unusable name with name_invalid and writes nothing' do
          patch "#{tags_path}/#{tag.id}", params: { name: 'a,b' }, headers: headers, as: :json

          expect(response).to have_http_status(:unprocessable_content)
          expect(json_body['error']).to eq('name_invalid')
          expect(tag.reload.name).to eq('kst acme')
        end
      end

      describe 'POST /tags/:id/merge' do
        it 'moves every tagging without creating duplicates and reports the counts' do
          source = in_org { create(:tag, organisation: organisation, name: 'kunde a') }
          target = in_org { create(:tag, organisation: organisation, name: 'kunde-a') }
          in_org do
            create(:tagging, tag: source, taggable: ticket)
            create(:tagging, tag: source, taggable: note)
            create(:tagging, tag: target, taggable: note)
          end

          post "#{tags_path}/#{source.id}/merge", params: { into: target.id }, headers: headers, as: :json

          expect(response).to have_http_status(:ok)
          expect(json_body.dig('data', 'affected')).to eq(
            'tickets' => 1, 'time_entries' => 0, 'notes' => 1, 'documents' => 0
          )
          expect(json_body.dig('data', 'duplicates')).to eq(1)
          in_org { expect(Tag.where(id: source.id)).to be_empty }
          in_org do
            expect(ticket.reload.tags.map(&:name)).to include('kunde-a')
            expect(note.reload.tags.map(&:name)).to include('kunde-a')
          end
          expect(note.taggings.where(tag_id: target.id).count).to eq(1)
        end

        it 'answers no_target when the target is not one of the organisation tags' do
          post "#{tags_path}/#{tag.id}/merge", params: { into: SecureRandom.uuid }, headers: headers, as: :json

          expect(response).to have_http_status(:unprocessable_content)
          expect(json_body['error']).to eq('no_target')
          in_org { expect(Tag.where(id: tag.id)).to exist }
        end
      end

      describe 'DELETE /tags/:id' do
        it 'removes the tag and every tagging, and records the affected counts in an activity' do
          delete "#{tags_path}/#{tag.id}", headers: headers

          expect(response).to have_http_status(:ok)
          expect(json_body.dig('data', 'affected')).to eq(
            'tickets' => 1, 'time_entries' => 1, 'notes' => 1, 'documents' => 1
          )
          in_org { expect(Tag.where(id: tag.id)).to be_empty }
          expect(Tagging.where(tag_id: tag.id)).to be_empty
          in_org do
            expect(ticket.reload.tags.map(&:name)).not_to include('kst acme')
            expect(note.reload.tags.map(&:name)).not_to include('kst acme')
            expect(document.reload.tags.map(&:name)).not_to include('kst acme')
            expect(time_session.reload.tags.map(&:name)).not_to include('kst acme')
          end

          activity = in_org { Activity.find_by(trackable_type: 'Tag', trackable_id: tag.id) }
          expect(activity).to be_present
          expect(activity.action).to eq('deleted')
          expect(activity.key).to eq('tag.deleted')
          expect(activity.actor).to eq(user)
          expect(activity.parameters['tag_name']).to eq('kst acme')
        end
      end
    end
  end
end
