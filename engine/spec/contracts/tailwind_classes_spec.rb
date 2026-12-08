# frozen_string_literal: true

require_relative '../engine_helper'

# Guard: upstream's Tailwind build does not scan `engine/`, so any class used in
# engine ERB templates or JavaScript modules must be one of:
#   1. an engine `.zp-wl-*` class defined in `zeitenplus/worklog.css`,
#   2. an upstream `sidebar-row*` class from `components/sidebar_nav.css`,
#   3. an upstream Bootstrap Icon (`bi` / `bi-*`) from `bootstrap-icons.min.css`,
#   4. an upstream utility class already present in `app/assets/builds/tailwind.css`.
RSpec.describe 'Engine view and JS CSS class contract' do
  let(:worklog_css) { File.read(Zeitenplus::Engine.root.join('app/assets/stylesheets/zeitenplus/worklog.css')) }
  let(:time_entry_css) { File.read(Zeitenplus::Engine.root.join('app/javascript/zeitenplus/time_entry_styles.js')) }
  let(:sidebar_css) { File.read(Rails.root.join('app/assets/stylesheets/components/sidebar_nav.css')) }
  let(:bootstrap_css) { File.read(Rails.root.join('node_modules/bootstrap-icons/font/bootstrap-icons.min.css')) }
  let(:tailwind_css) { File.read(Rails.root.join('app/assets/builds/tailwind.css')) }

  let(:defined_worklog_classes) do
    worklog_css.scan(/\.(zp-wl-[a-zA-Z0-9_-]+)/).flatten.to_set
  end

  let(:defined_time_entry_classes) do
    time_entry_css.scan(/\.(zp-te-[a-zA-Z0-9_-]+)/).flatten.to_set
  end

  let(:defined_sidebar_classes) do
    sidebar_css.scan(/\.(sidebar-row(?:__[a-z0-9_-]+|--[a-z0-9_-]+)?)/).flatten.to_set
  end

  let(:defined_bootstrap_icons) do
    bootstrap_css.scan(/\.(bi-[a-z0-9-]+)::?before/).flatten.to_set
  end

  def tailwind_class_present?(css, token)
    escaped = Regexp.escape(token.gsub(%r{([:\[\]/.!])}, '\\\\\\1'))
    css.match?(/(?<![a-zA-Z0-9_-])\.#{escaped}(?![a-zA-Z0-9_-])/)
  end

  def extract_erb_static_classes(erb)
    cleaned = erb.gsub(/<%#.*?%>/m, '')
    tokens = []

    # Static text inside class="..." (strip tokens containing embedded ERB interpolation)
    cleaned.scan(/\bclass="([^"]*)"/).each do |match|
      static = match[0].gsub(/[^\s"]*<%.*?%>[^\s"]*/m, ' ')
      tokens.concat(static.split(/\s+/))
    end

    # String literals inside ERB expressions that also contain class/tag helpers
    cleaned.scan(/<%[=-]?(.*?)%>/m).each do |expr|
      next unless expr[0].match?(/\b(?:class|classes|zp-wl-|zp-te-|bi-)\b/)

      expr[0].scan(%r{['"]([a-zA-Z0-9_:/\[\].-]+(?:\s+[a-zA-Z0-9_:/\[\].-]+)*)['"]}).each do |lit|
        lit[0].split(/\s+/).each do |word|
          next if word.end_with?('--')

          tokens << word if word.start_with?('zp-wl-', 'zp-te-', 'bi-', 'sidebar-row', 'sr-only') || word == 'bi'
        end
      end
    end

    tokens.reject(&:blank?).uniq
  end

  def extract_js_classes(source)
    cleaned = source.lines.reject { |l| l.lstrip.start_with?('//', '*', '/*') }.join
    tokens = []

    cleaned.scan(/(?:\bclassName\s*=\s*|classList\.(?:add|remove|toggle)\(\s*|[A-Z_]+_CLASS\s*=\s*)["'`]([^"'`]+)["'`]/).each do |m|
      static = m[0].gsub(/\$\{[^}]+\}/, ' ')
      tokens.concat(static.split(/\s+/))
    end

    # Known string literals appended via template interpolation for active class
    cleaned.scan(/["'`](sidebar-row--active|zp-wl-[a-z0-9_-]+|zp-te-[a-z0-9_-]+)["'`]/).each do |m|
      tokens << m[0]
    end

    tokens.reject(&:blank?).uniq
  end

  def verify_tokens!(tokens, file_label)
    tokens.each do |token|
      next if token == 'bi'

      if token.start_with?('zp-wl-')
        expect(defined_worklog_classes).to include(token),
                                           "Undefined .zp-wl-* class #{token.inspect} in #{file_label}"
      elsif token.start_with?('zp-te-')
        expect(defined_time_entry_classes).to include(token),
                                              "Undefined .zp-te-* class #{token.inspect} in #{file_label}"
      elsif token.start_with?('sidebar-row')
        expect(defined_sidebar_classes).to include(token),
                                           "Undefined sidebar-row class #{token.inspect} in #{file_label}"
      elsif token.start_with?('bi-')
        expect(defined_bootstrap_icons).to include(token),
                                           "Unknown Bootstrap Icon #{token.inspect} in #{file_label}"
      else
        expect(tailwind_class_present?(tailwind_css, token)).to be(true),
                                                                "Tailwind class #{token.inspect} in #{file_label} is missing from upstream app/assets/builds/tailwind.css"
      end
    end
  end

  it 'uses only defined CSS, icon, or upstream-built Tailwind classes in engine views' do
    view_files = Dir[Zeitenplus::Engine.root.join('app/views/**/*.{erb,html}').to_s].sort
    expect(view_files).not_to be_empty

    view_files.each do |file|
      rel = Pathname.new(file).relative_path_from(Zeitenplus::Engine.root).to_s
      tokens = extract_erb_static_classes(File.read(file))
      verify_tokens!(tokens, rel)
    end
  end

  it 'uses only defined CSS, icon, or upstream-built Tailwind classes in engine Stimulus controllers' do
    js_files = Dir[Zeitenplus::Engine.root.join('app/javascript/**/*.js').to_s].sort
    expect(js_files).not_to be_empty

    js_files.each do |file|
      rel = Pathname.new(file).relative_path_from(Zeitenplus::Engine.root).to_s
      tokens = extract_js_classes(File.read(file))
      verify_tokens!(tokens, rel)
    end
  end

  it 'defines every dynamically interpolated .zp-wl-* modifier class in worklog.css' do
    expected_modifiers = %w[
      zp-wl-status-badge--billed
      zp-wl-status-badge--unbilled
      zp-wl-kpi-delta--up
      zp-wl-kpi-delta--down
      zp-wl-kpi-delta--flat
      zp-wl-block--compact
      zp-wl-block--medium
      zp-wl-block--full
      zp-wl-block--overlapping
      zp-wl-block--billed
    ]

    expected_modifiers.each do |klass|
      expect(defined_worklog_classes).to include(klass),
                                         "Missing interpolated .zp-wl-* modifier class #{klass.inspect} in worklog.css"
    end
  end
end
