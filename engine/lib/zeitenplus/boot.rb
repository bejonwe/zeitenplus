# frozen_string_literal: true

module Zeitenplus
  # Boots the engine from config/initializers/zeitenplus.rb.
  #
  # Why this file exists: Rails computes its initializer chain before it loads
  # config/initializers, so an engine required there never gets its own
  # initializers (`:set_autoload_paths`, `:add_routing_paths`, `:add_locales`)
  # run. The application has to name them itself. Each block below is the
  # engine initializer it replaces, and spec/boot_spec.rb pins all of them.
  module Boot
    AUTOLOAD_DIRS = %w[app/controllers app/helpers app/jobs app/mailers app/models
                       app/policies app/services app/validators].freeze

    # Versions that shipped before Zeiten+ moved its migration ledger out of
    # Rails' shared `schema_migrations` into `plus_schema_migrations`.
    LEGACY_MIGRATIONS = {
      '20261203120000' => 'plus_token_permissions',
      '20261203120100' => 'plus_external_refs',
      '20261203120200' => 'plus_email_routing_rules',
      '20261203130000' => 'plus_time_session_spans',
      '20261208120000' => 'plus_active_time_sessions'
    }.freeze
    COLLIDING_UPSTREAM_VERSION = '20261208120000'

    def self.install!(app)
      require 'zeitenplus/engine'
      engine = Zeitenplus::Engine

      add_autoload_paths(engine)
      add_eager_load_paths(engine)
      add_locales(engine)
      add_view_paths(engine)
      add_javascript(app, engine)
      add_stylesheets(app, engine)
      mount_after_initialize(app, engine)
      install_hooks(app)
      true
    end

    # The engine's `db/migrate` directory is intentionally NOT appended to
    # `app.config.paths['db/migrate']`. On a fresh database, `db:prepare` loads
    # upstream's `db/schema.rb` and runs `assume_migrated_upto_version` over
    # every registered migration path, which would mark older `plus_*`
    # timestamps as run without creating their tables once an upstream release
    # carries a newer schema version. Engine migrations run through their own
    # MigrationContext backed by `plus_schema_migrations` via
    # `bin/rails zeitenplus:db:migrate` instead.
    def self.migration_paths(engine = Zeitenplus::Engine)
      [engine.root.join('db/migrate').to_s]
    end

    def self.schema_migration(pool = ActiveRecord::Base.connection_pool)
      require 'zeitenplus/schema_migration'
      Zeitenplus::SchemaMigration.new(pool)
    end

    def self.migration_context(pool = ActiveRecord::Base.connection_pool)
      ActiveRecord::MigrationContext.new(
        migration_paths,
        schema_migration(pool),
        pool.internal_metadata
      )
    end

    def self.reconcile_legacy_versions!(pool = ActiveRecord::Base.connection_pool)
      pool.with_connection do |connection|
        core_sm = pool.schema_migration
        next unless core_sm.table_exists?

        legacy_tables = LEGACY_MIGRATIONS.select { |_version, table_name| connection.data_source_exists?(table_name) }
        next if legacy_tables.empty?

        plus_sm = schema_migration(pool)
        plus_sm.create_table
        recorded_plus = plus_sm.versions
        recorded_core = core_sm.versions
        core_file_versions = core_migration_versions

        legacy_tables.each_key do |version|
          plus_sm.create_version(version) unless recorded_plus.include?(version)
          next unless recorded_core.include?(version)

          if !core_file_versions.include?(version) ||
             (version == COLLIDING_UPSTREAM_VERSION && !colliding_upstream_migration_applied?(connection))
            core_sm.delete_version(version)
          end
        end
      end
    rescue ActiveRecord::NoDatabaseError, ActiveRecord::ConnectionNotEstablished
      nil
    end

    def self.migrate!(pool = ActiveRecord::Base.connection_pool)
      reconcile_legacy_versions!(pool)
      schema_migration(pool).create_table
      migration_context(pool).migrate
    end

    def self.core_migration_versions
      Rails.application.config.paths['db/migrate'].flat_map do |dir|
        Dir.glob(Rails.root.join(dir.to_s, '*.rb')).filter_map { |path| File.basename(path)[/\A(\d+)_/, 1] }
      end.uniq
    end
    private_class_method :core_migration_versions

    def self.colliding_upstream_migration_applied?(connection)
      connection.data_source_exists?('conversation_invitations') &&
        connection.column_exists?(:conversation_invitations, :sent_at)
    end
    private_class_method :colliding_upstream_migration_applied?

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

    # The engine's initializers never run (see the top of this file), so its own
    # config/importmap.rb is not in the app's importmap paths and its
    # app/javascript is not on the asset load path. Both are added here:
    #
    # * Sprockets must resolve `controllers/plus/…` so the importmap's resolved
    #   asset path has a digest in production and test.
    # * importmap-rails drew the app's own file during its railtie initializer,
    #   which ran before this one; the engine file is drawn here by hand and
    #   registered in `paths`, so importmap's reloader redraws it on a change.
    def self.add_javascript(app, engine)
      javascript = engine.root.join('app/javascript')
      return unless File.directory?(javascript)

      if app.config.respond_to?(:assets)
        paths = app.config.assets.paths
        paths << javascript.to_s unless paths.include?(javascript.to_s)
        # The app's manifest.js lists its own javascript tree; the engine lives
        # outside it, so every module is named exactly. A glob would not do:
        # Sprockets' precompiled-asset check asks the manifest for logical paths,
        # and it does not expand globs there.
        if app.config.assets.respond_to?(:precompile)
          modules = Dir[javascript.join('controllers/plus/*.js')].sort.map do |file|
            "controllers/plus/#{File.basename(file)}"
          end
          shared_modules = Dir[javascript.join('zeitenplus/*.js')].sort.map do |file|
            "zeitenplus/#{File.basename(file)}"
          end
          app.config.assets.precompile.concat(modules + shared_modules)
        end
      end

      importmap = engine.root.join('config/importmap.rb').to_s
      return unless File.exist?(importmap)

      app.config.importmap.paths << importmap unless app.config.importmap.paths.include?(importmap)
      app.importmap.draw(importmap) if app.respond_to?(:importmap) && app.importmap
    end

    # The engine's stylesheets live outside the host app's app/assets/stylesheets
    # tree, so both the Sprockets asset load path and explicit precompile list
    # must include them for digest resolution in test and production.
    def self.add_stylesheets(app, engine)
      stylesheets = engine.root.join('app/assets/stylesheets')
      return unless File.directory?(stylesheets)
      return unless app.config.respond_to?(:assets)

      paths = app.config.assets.paths
      paths << stylesheets.to_s unless paths.include?(stylesheets.to_s)
      return unless app.config.assets.respond_to?(:precompile)

      sheets = Dir[stylesheets.join('zeitenplus/*.css')].sort.map do |file|
        "zeitenplus/#{File.basename(file)}"
      end
      sheets.each do |sheet|
        app.config.assets.precompile << sheet unless app.config.assets.precompile.include?(sheet)
      end
    end

    # The engine's routes file is not in the app's routes reloader (the engine's
    # :add_routing_paths never ran), so it is loaded via `load` each time routes
    # are drawn or reloaded.
    def self.load_routes(engine)
      load engine.root.join('config/routes.rb').to_s
    end

    # Defer drawing engine routes until Rails draws application routes. Calling
    # `Engine.routes.draw` eagerly during `after_initialize` triggers Devise's
    # `RouteSet#finalize!` before `config/routes.rb` populates `Devise.mappings`,
    # skipping Devise's `:user` Warden session serializers in lazy-route
    # environments (test/development). Registering on `app.routes.prepend` and
    # `app.routes.append` keeps `/api/plus` mounted ahead of catch-alls and draws
    # the engine's routes after `devise_for :users`.
    def self.mount_after_initialize(app, engine)
      app.routes.prepend do
        mount engine => '/api/plus', as: :zeitenplus
        get '/org/:organisation_id/zeiten-plus',
            to: 'zeitenplus/worklog#index',
            as: :zeitenplus_organisation_worklog
      end
      app.routes.append do
        Zeitenplus::Boot.load_routes(engine)
      end
    end

    # The engine's own :add_to_prepare_blocks initializer never runs, so the
    # hook registry is attached to the application's to_prepare list directly.
    def self.install_hooks(app)
      app.config.to_prepare do
        Zeitenplus::Hooks.install!
      end
    end
  end
end
