# frozen_string_literal: true

LalabasePlus::Engine.routes.draw do
  # `scope module:` puts the controllers under LalabasePlus::Api; the mount at
  # /api/plus (LalabasePlus::Boot.mount) makes the public paths the plan names:
  # /api/plus/v1/... and /api/plus/mcp.
  scope module: 'lalabase_plus/api' do
    namespace :v1 do
      resource :me, only: :show, controller: 'me'

      # R4 §1 — add/remove tag names on one ticket.
      post 'tickets/:id/tags', to: 'ticket_tags#update'

      # R6 — time entries: list, read, update, soft delete.
      resources :time_sessions, only: %i[index show update destroy]

      # R2 — project configuration.
      resources :organisations, only: [] do
        resources :projects, only: :create, controller: 'projects'
      end
      resources :projects, only: :update, controller: 'projects'
    end

    # MCP+ — the core tool list plus the plus tools, same token, one server.
    post 'mcp', to: 'mcp#handle', format: false
  end
end
