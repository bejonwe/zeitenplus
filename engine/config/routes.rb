# frozen_string_literal: true

Zeitenplus::Engine.routes.draw do
  # `scope module:` puts the controllers under Zeitenplus::Api; the mount at
  # /api/plus (Zeitenplus::Boot.mount) makes the public paths the plan names:
  # /api/plus/v1/... and /api/plus/mcp.
  scope module: 'zeitenplus/api' do
    namespace :v1 do
      resource :me, only: :show, controller: 'me'

      # R4 §1 — add/remove tag names on one ticket.
      post 'tickets/:id/tags', to: 'ticket_tags#update'

      # R5 — a ticket's move impact and the move itself; sub-tasks read.
      resources :tickets, only: [] do
        member do
          get :move_preflight
          post :move
          get :subtasks
        end
      end

      # Billing write-back — time entries into the Abrechnung of one invoice
      # number, marked billed (admin). Declared before the resource routes.
      post 'time_sessions/bill', to: 'time_session_billings#create', format: false

      # R6 — time entries: list, read, update, soft delete.
      resources :time_sessions, only: %i[index show update destroy]

      # R7 — create one ticket with assignees, status and tags in one call.
      resources :projects, only: [] do
        resources :tickets, only: :create, controller: 'tickets'
      end

      # R2 — project configuration.
      resources :organisations, only: [] do
        resources :projects, only: :create, controller: 'projects'
      end
      resources :projects, only: :update, controller: 'projects'

      # R3 — one option of a select/multiselect definition. The definition is
      # addressed by id or by name (`status`), the option by its value.
      resources :projects, only: [] do
        resources :ticket_attribute_definitions, only: [] do
          post 'options', to: 'ticket_attribute_options#create', as: :options
          patch 'options/:option_value', to: 'ticket_attribute_options#update', as: :option, format: false
          post 'options/:option_value/merge', to: 'ticket_attribute_options#merge', as: :option_merge, format: false
        end
      end

      # R4 §4-5 — the tag directory and the admin writes.
      resources :organisations, only: [] do
        resources :tags, only: %i[index update destroy], controller: 'organisations/tags' do
          post :merge, on: :member
        end
      end

      # R8 option A: one external id (an email Message-ID) -> its ticket/comment.
      resource :external_refs, only: :show, controller: 'external_refs'

      resources :tickets, only: [] do
        resources :posts, only: :create, controller: 'posts'
        resources :email_replies, only: :create, controller: 'email_replies'
        # R6 §2 / S5 / S7.2 — book time on a ticket (tags and start/end included).
        resources :time_sessions, only: :create, controller: 'time_sessions'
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

  # R1 §5 — the web enhancement reads one span (the edit form's prefill) and a
  # whole page of them in one request (the list). These are browser-session
  # routes on purpose: they inherit ::Organisations::BaseController, so the
  # normal login, active membership and tenant apply, and the caller's
  # TimeSessionPolicy decides what is visible. No personal access token.
  scope module: 'zeitenplus' do
    get 'time_sessions/spans', to: 'time_sessions/spans#index', format: false
    get 'time_sessions/:id/span', to: 'time_sessions/spans#show', format: false
    resources :active_time_sessions,
              path: 'time_sessions/active',
              controller: 'time_sessions/active',
              only: %i[index create update destroy],
              format: false do
      post :finish, on: :member
    end
  end
end
