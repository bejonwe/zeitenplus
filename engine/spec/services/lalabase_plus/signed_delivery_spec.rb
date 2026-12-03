# frozen_string_literal: true

require_relative '../../engine_helper'

RSpec.describe LalabasePlus::Webhooks::SignedDelivery do
  let(:payload) { { 'event' => 'email_reply', 'ticket_id' => 'abc' } }
  let(:body) { JSON.generate(payload) }
  let(:secret) { 'top-secret' }
  let(:url) { 'https://n8n.example.test/webhook' }

  it 'signs the exact body with HMAC-SHA256' do
    expect(described_class.signature(secret: secret, body: body))
      .to eq(OpenSSL::HMAC.hexdigest('SHA256', secret, body))
  end

  it 'posts the JSON with the signature header' do
    http = double('http')
    received = {}
    allow(Net::HTTP).to receive(:start).and_yield(http)
    allow(http).to receive(:request) do |request|
      received[:body] = request.body
      received[:signature] = request['X-Plus-Signature']
      received[:content_type] = request['Content-Type']
      Net::HTTPOK.new('1.1', '200', 'OK')
    end

    described_class.call(url: url, payload: payload, secret: secret)

    expect(received[:body]).to eq(body)
    expect(received[:content_type]).to eq('application/json')
    expect(received[:signature]).to eq(OpenSSL::HMAC.hexdigest('SHA256', secret, body))
  end

  it 'raises when the endpoint fails' do
    http = double('http')
    allow(Net::HTTP).to receive(:start).and_yield(http)
    allow(http).to receive(:request).and_return(Net::HTTPInternalServerError.new('1.1', '500', 'Error'))

    expect do
      described_class.call(url: url, payload: payload, secret: secret)
    end.to raise_error(described_class::DeliveryFailed)
  end
end
