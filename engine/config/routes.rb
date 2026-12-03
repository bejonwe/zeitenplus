# frozen_string_literal: true

LalabasePlus::Engine.routes.draw do
  # `scope module:` puts the controllers under LalabasePlus::Api; the mount at
  # /api/plus (LalabasePlus::Boot.mount) makes the public paths the plan names:
  # /api/plus/v1/... and /api/plus/mcp.
  scope module: 'lalabase_plus/api' do
    namespace :v1 do
      resource :me, only: :show, controller: 'me'

      # R3: one option of a select/multiselect definition. The definition is
      # addressed by id or by name (`status`), the option by its value.
      resources :projects, only: [] do
        resources :ticket_attribute_definitions, only: [] do
          post 'options', to: 'ticket_attribute_options#create', as: :options
          patch 'options/:option_value', to: 'ticket_attribute_options#update', as: :option, format: false
          post 'options/:option_value/merge', to: 'ticket_attribute_options#merge', as: :option_merge, format: false
        end
      end
    end

    # MCP+ — the core tool list plus the plus tools, same token, one server.
    post 'mcp', to: 'mcp#handle', format: false
  end
end
