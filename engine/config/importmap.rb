# frozen_string_literal: true

# The engine's own Stimulus modules. LalabasePlus::Boot adds this file to
# Rails.application.config.importmap.paths and draws it (the engine's
# initializers never run), so the core's `eagerLoadControllersFrom("controllers")`
# finds `controllers/plus/...` in every environment, not only in development.
#
# `preload: false`: the modules only matter on pages that render a time form or
# a time list, and the core already preloads its own controllers.
pin_all_from LalabasePlus::Engine.root.join('app/javascript/controllers/plus').to_s,
             under: 'controllers/plus', preload: false
