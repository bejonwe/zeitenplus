# frozen_string_literal: true

require_relative '../../../engine_helper'

# POST /api/plus/v1/projects/:project_id/tickets (R7): the core create fields
# plus assignee_ids, status and tags through the shared CreateWithExtras rule.
#
# Pinned here: the 201 summary, the coded refusals with nothing created,
# idempotent replay, the read-only gate and the token's reach (404, never 403).
RSpec.describe 'POST /api/plus/v1/projects/:project_id/tickets', type: :request do
  let(:organisation) { create(:organisation) }
  let(:other_organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:project) { create_plus_project(organisation) }
  let!(:status_definition) { create_status_definition(project) }
  let(:assignee) { create_plus_actor(organisation: organisation) }
  let(:token) { create_plus_token(user: user, organisation: organisation, read_only: false) }

  before do
    grant_ticket_access(user: user, project: project)
    grant_ticket_access(user: assignee, project: project)
  end

  after { ActsAsTenant.current_tenant = nil }

  def in_org(&) = ActsAsTenant.with_tenant(organisation, &)

  def post_ticket(body, project_id: project.id, pat: token, idempotency_key: nil)
    headers = plus_auth_headers(pat).merge('Content-Type' => 'application/json')
    headers['Idempotency-Key'] = idempotency_key if idempotency_key
    post "/api/plus/v1/projects/#{project_id}/tickets", params: { ticket: body }.to_json, headers: headers
  end

  let(:body) do
    {
      title: 'Login bricht ab',
      summary: 'Kurzfassung',
      description: 'Der Login endet mit einem Fehler.',
      ticket_type: 'support',
      status: 'new',
      assignee_ids: ['me', assignee.id],
      tags: ['KST ACME']
    }
  end

  it 'creates the ticket with status, assignees and tags and answers the summary' do
    post_ticket(body)

    expect(response).to have_http_status(:created)
    ticket = in_org { Ticket.find_by!(project: project, title: 'Login bricht ab') }
    expect(json_body['data']).to eq(
      'id' => ticket.id, 'number' => ticket.number, 'title' => 'Login bricht ab',
      'status' => 'new', 'parent_id' => nil,
      'assignees' => [
        { 'id' => assignee.id, 'name' => assignee.display_name },
        { 'id' => user.id, 'name' => user.display_name }
      ].sort_by { |entry| [entry['name'].downcase, entry['id']] },
      'tags' => ['kst acme']
    )
    in_org do
      expect(ticket.custom_attributes['status']).to eq('new')
      expect(ticket.assignees.map(&:id).sort).to eq([user.id, assignee.id].sort)
      expect(ticket.tag_list).to eq(['kst acme'])
    end
  end

  it 'refuses an unknown status with status_not_allowed and creates nothing' do
    post_ticket(body.merge(status: 'nicht_erlaubt'))

    expect(response).to have_http_status(:unprocessable_content)
    expect(json_body['error']).to eq('status_not_allowed')
    expect(json_body['code']).to eq('refused')
    expect(json_body['reason']).to eq('status_not_allowed')
    in_org { expect(Ticket.count).to eq(0) }
  end

  it 'refuses an assignee who may not be assigned and creates nothing' do
    post_ticket(body.merge(assignee_ids: [create(:user).id]))

    expect(response).to have_http_status(:unprocessable_content)
    expect(json_body['error']).to eq('assignee_not_allowed')
    in_org { expect(Ticket.count).to eq(0) }
  end

  it 'refuses an invalid tag with tag_invalid and creates nothing' do
    post_ticket(body.merge(tags: ['kst, acme']))

    expect(response).to have_http_status(:unprocessable_content)
    expect(json_body['error']).to eq('tag_invalid')
    expect(json_body['reason']).to eq('tag_invalid')
    in_org do
      expect(Ticket.count).to eq(0)
      expect(Tag.count).to eq(0)
    end
  end

  it 'is idempotent: the same Idempotency-Key replays the first answer and creates once' do
    post_ticket(body, idempotency_key: 's3-create-1')
    first = json_body
    first_status = response.status

    post_ticket(body, idempotency_key: 's3-create-1')

    expect(response.status).to eq(first_status)
    expect(json_body).to eq(first)
    in_org { expect(Ticket.count).to eq(1) }
  end

  it 'refuses a read-only token with 403 and creates nothing' do
    read_only = create_plus_token(user: user, organisation: organisation, read_only: true)

    post_ticket(body, pat: read_only)

    expect(response).to have_http_status(:forbidden)
    expect(json_body['code']).to eq('read_only')
    in_org { expect(Ticket.count).to eq(0) }
  end

  it 'answers 404 for a project of another organisation and creates nothing' do
    foreign_project = create_plus_project(other_organisation)

    post_ticket(body, project_id: foreign_project.id)

    expect(response).to have_http_status(:not_found)
    ActsAsTenant.with_tenant(other_organisation) { expect(Ticket.count).to eq(0) }
  end

  it 'answers 404 for a project outside a project-limited token' do
    other_project = create_plus_project(organisation)
    limited = create_plus_token(user: user, organisation: organisation, read_only: false,
                                project_scopes: { organisation => [other_project] })

    post_ticket(body, pat: limited)

    expect(response).to have_http_status(:not_found)
    in_org { expect(Ticket.count).to eq(0) }
  end

  describe 'sub-tasks (parent_id)' do
    let!(:parent) { create_plus_ticket(project: project, creator: user, title: 'Parent ticket') }

    it 'creates a sub-task and a nested grandchild and returns parent_id' do
      post_ticket(body.merge(title: 'Child task', parent_id: parent.id))

      expect(response).to have_http_status(:created)
      child_id = json_body.dig('data', 'id')
      expect(json_body.dig('data', 'parent_id')).to eq(parent.id)

      # Two complete creates in one example compare the nested hierarchy; pause
      # Prosopite across requests (each request runs once on its own).
      Prosopite.pause do
        post_ticket({ title: 'Grandchild task', parent_id: child_id })
      end

      expect(response).to have_http_status(:created)
      expect(json_body.dig('data', 'parent_id')).to eq(child_id)
      in_org do
        expect(Ticket.find(child_id).parent_id).to eq(parent.id)
        expect(Ticket.find(json_body.dig('data', 'id')).parent_id).to eq(child_id)
      end
    end

    it 'refuses a malformed parent_id string or non-scalar value without creating anything' do
      Prosopite.pause do
        ['not-a-uuid', ['bad']].each do |bad_parent|
          post_ticket(body.merge(parent_id: bad_parent))

          expect(response).to have_http_status(:unprocessable_content)
          expect(json_body['error']).to eq('invalid_input')
          expect(json_body['code']).to eq('invalid_input')
        end
      end
      in_org do
        expect(Ticket.count).to eq(1)
        expect(Tag.count).to eq(0)
      end
    end

    it 'refuses missing, foreign-project, foreign-org, and out-of-reach parents identically' do
      sibling_project = create_plus_project(organisation)
      sibling_parent = create_plus_ticket(project: sibling_project, creator: user)
      foreign_project = create_plus_project(other_organisation)
      foreign_parent = create_plus_ticket(project: foreign_project, creator: create_plus_actor(organisation: other_organisation))

      limited = create_plus_token(user: user, organisation: organisation, read_only: false,
                                  project_scopes: { organisation => [project] })

      # Multiple independent requests in one example to compare identical bodies.
      responses = Prosopite.pause do
        list = [SecureRandom.uuid, sibling_parent.id, foreign_parent.id].map do |parent_id|
          post_ticket(body.merge(parent_id: parent_id))
          [response.status, json_body]
        end
        post_ticket(body.merge(parent_id: sibling_parent.id), pat: limited)
        list << [response.status, json_body]
      end

      expect(responses.uniq.size).to eq(1)
      expect(responses.first[0]).to eq(422)
      expect(responses.first[1]).to include(
        'error' => 'parent_not_found', 'code' => 'refused', 'reason' => 'parent_not_found'
      )
      in_org do
        expect(project.tickets.where.not(id: parent.id)).to be_empty
        expect(Tag.count).to eq(0)
      end
    end

    it 'replays idempotent sub-task creation once for the same Idempotency-Key' do
      post_ticket(body.merge(parent_id: parent.id), idempotency_key: 'subtask-create-1')
      first = json_body
      expect(response).to have_http_status(:created)

      post_ticket(body.merge(parent_id: parent.id), idempotency_key: 'subtask-create-1')

      expect(response).to have_http_status(:created)
      expect(json_body).to eq(first)
      in_org { expect(parent.reload.children.count).to eq(1) }
    end
  end

  describe 'external refs (the email pipeline stores a Message-ID)' do
    it 'stores the refs on the created ticket' do
      post_ticket(body.merge(external_refs: [{ kind: 'email_message_id', value: '<abc@example.org>' }]))

      expect(response).to have_http_status(:created)
      in_org do
        ticket = Ticket.find(json_body.dig('data', 'id'))
        ref = Zeitenplus::ExternalRef.find_by(kind: 'email_message_id', value: '<abc@example.org>')
        expect(ref.record).to eq(ticket)
      end
    end

    it 'answers the ticket that already carries the ref and creates nothing' do
      refs = [{ kind: 'email_message_id', value: '<abc@example.org>' }]
      post_ticket(body.merge(external_refs: refs))
      first_id = json_body.dig('data', 'id')

      post_ticket(body.merge(title: 'Zweite Zustellung', external_refs: refs))

      expect(response).to have_http_status(:created)
      expect(json_body.dig('data', 'id')).to eq(first_id)
      in_org { expect(Ticket.count).to eq(1) }
    end

    it 'refuses a replay that names another parent than the stored ticket has' do
      refs = [{ kind: 'email_message_id', value: '<abc@example.org>' }]
      parent = create_plus_ticket(project: project, creator: user)
      post_ticket(body.merge(external_refs: refs))

      post_ticket(body.merge(title: 'Zweite Zustellung', parent_id: parent.id, external_refs: refs))

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_body['reason']).to eq('parent_mismatch')
      in_org { expect(project.tickets.count).to eq(2) }
    end

    it 'refuses a malformed ref and creates nothing' do
      post_ticket(body.merge(external_refs: [{ kind: '', value: '<abc@example.org>' }]))

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_body['reason']).to eq('external_ref_invalid')
      in_org { expect(Ticket.count).to eq(0) }
    end
  end
end
