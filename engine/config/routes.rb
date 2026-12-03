# frozen_string_literal: true

LalabasePlus::Engine.routes.draw do
  # `scope module:` puts the controllers under LalabasePlus::Api; the mount at
  # /api/plus (LalabasePlus::Boot.mount) makes the public paths the plan names:
  # /api/plus/v1/... and /api/plus/mcp.
  scope module: 'lalabase_plus/api' do
    namespace :v1 do
      resource :me, only: :show, controller: 'me'

      resources :organisations, only: [] do
        resources :tags, only: %i[index update destroy], controller: 'organisations/tags' do
          post :merge, on: :member
        end
      end
    end

    # MCP+ — the core tool list plus the plus tools, same token, one server.
    post 'mcp', to: 'mcp#handle', format: false
  end
end
