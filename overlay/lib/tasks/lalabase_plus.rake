# frozen_string_literal: true

# The lalabase_plus engine is required from an initializer, not from the
# Gemfile (docs/UPGRADING.md), so Rake's load_tasks never discovers
# plus/engine/lib/tasks automatically. This additive file hands the engine's
# tasks to Rake without editing any upstream file.
load Rails.root.join('plus/engine/lib/tasks/plus.rake').to_s
