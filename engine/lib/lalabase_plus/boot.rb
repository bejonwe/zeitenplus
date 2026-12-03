# frozen_string_literal: true

module LalabasePlus
  # Boots the engine from config/initializers/lalabase_plus.rb.
  #
  # Why this file exists: Rails computes its initializer chain before it loads
  # config/initializers, so an engine required there never gets its own
  # initializers (`:set_autoload_paths`, `:add_routing_paths`, `:add_locales`)
  # run. The application has to name them itself. Each block below is the
  # engine initializer it replaces, and spec/boot_spec.rb pins all of them.
  module Boot
    AUTOLOAD_DIRS = %w[app/controllers app/helpers app/jobs app/mailers app/models
                       app/policies app/services app/validators].freeze

    def self.install!(app)
      require 'lalabase_plus/engine'
      engine = LalabasePlus::Engine

      add_autoload_paths(engine)
      add_eager_load_paths(engine)
      add_migration_path(app, engine)
      add_locales(engine)
      add_view_paths(engine)
      mount_after_initialize(app, engine)
      install_hooks(app)
      true
    end

    def self.add_autoload_paths(engine)
      dirs = AUTOLOAD_DIRS.map { |dir| engine.root.join(dir).to_s }.select { |dir| File.directory?(dir) }
      existing = ActiveSupport::Dependencies.autoload_paths
      # setup_main_autoloader (Finisher) hands this list to Zeitwerk after the
      # initializers, so a path added here is autoloaded like any host path.
      dirs.each { |dir| existing << dir unless existing.include?(dir) }
    end

    def self.add_eager_load_paths(engine)
      dirs = AUTOLOAD_DIRS.map { |dir| engine.root.join(dir).to_s }.select { |dir| File.directory?(dir) }
      dirs.each { |dir| ActiveSupport::Dependencies._eager_load_paths << dir }
    end

    def self.add_migration_path(app, engine)
      path = engine.root.join('db/migrate').to_s
      app.config.paths['db/migrate'] << path unless app.config.paths['db/migrate'].include?(path)
    end

    def self.add_locales(engine)
      files = Dir[engine.root.join('config/locales/*.{rb,yml}')].sort
      I18n.load_path |= files
    end

    def self.add_view_paths(engine)
      views = engine.root.join('app/views')
      return unless File.directory?(views)

      ActiveSupport.on_load(:action_controller) do
        prepend_view_path(views.to_s) if respond_to?(:prepend_view_path)
      end
    end

    # The engine's routes file is not in the app's routes reloader (the engine's
    # :add_routing_paths never ran), so it is drawn once here.
    def self.load_routes(engine)
      require engine.root.join('config/routes.rb').to_s
    end

    # The engine's routes file is not in the app's routes reloader (the engine's
    # :add_routing_paths never ran), so it is drawn here. Also after_initialize:
    # drawing a route set finalizes it, and Devise's finalize hook needs the
    # Warden configuration its own after_initialize block builds.
    def self.mount_after_initialize(app, engine)
      app.config.after_initialize do |application|
        load_routes(engine)
        application.routes.prepend do
          mount engine => '/api/plus', as: :lalabase_plus
        end
        application.reload_routes!
      end
    end

    # The engine's own :add_to_prepare_blocks initializer never runs, so the
    # hook registry is attached to the application's to_prepare list directly.
    def self.install_hooks(app)
      app.config.to_prepare do
        LalabasePlus::Hooks.install!
      end
    end
  end
end
