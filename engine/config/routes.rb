# frozen_string_literal: true

LalabasePlus::Engine.routes.draw do
  # `scope module:` puts the controllers under LalabasePlus::Api; the mount at
  # /api/plus (LalabasePlus::Boot.mount) makes the public paths the plan names:
  # /api/plus/v1/... and /api/plus/mcp.
  scope module: 'lalabase_plus/api' do
    namespace :v1 do
      resource :me, only: :show, controller: 'me'

      # R8 option A: one external id (an email Message-ID) -> its ticket/comment.
      resource :external_refs, only: :show, controller: 'external_refs'

      resources :tickets, only: [] do
        resources :posts, only: :create, controller: 'posts'
        resources :email_replies, only: :create, controller: 'email_replies'
      end

      resources :posts, only: [] do
        resources :attachments, only: :create, controller: 'attachments'
      end

      resources :organisations, only: [] do
        resources :email_routing_rules, only: %i[index create update destroy],
                                        controller: 'email_routing_rules'
      end
    end

    # MCP+ — the core tool list plus the plus tools, same token, one server.
    post 'mcp', to: 'mcp#handle', format: false
  end
end
