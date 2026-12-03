# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe 'GET /api/plus/v1/me', type: :request do
  let(:organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:token) { create_plus_token(user: user, organisation: organisation) }
  let(:headers) { plus_auth_headers(token) }

  it 'refuses a request without a token' do
    get '/api/plus/v1/me'

    expect(response).to have_http_status(:unauthorized)
    expect(json_body['error']).to eq('unauthorized')
  end

  it 'answers with the engine version and no admin writes by default' do
    get '/api/plus/v1/me', headers: headers

    expect(response).to have_http_status(:ok)
    expect(json_body.dig('data', 'plus_version')).to eq(LalabasePlus::VERSION)
    expect(json_body.dig('data', 'admin_writes')).to be(false)
  end

  it 'carries every field of the core /me answer, with the same values' do
    get '/api/v1/me', headers: headers
    core = json_body['data']

    get '/api/plus/v1/me', headers: headers
    plus = json_body['data']

    expect(plus).to include(core)
  end
end
