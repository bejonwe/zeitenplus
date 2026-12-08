# frozen_string_literal: true

require_relative 'engine_helper'
require 'fileutils'
require 'open3'
require 'tmpdir'

RSpec.describe 'versioning and release script' do
  let(:repo_root) { File.expand_path('..', File.realpath(Zeitenplus::Engine.root)) }
  let(:release_script) { File.join(repo_root, 'script/release') }

  def run_release(*args, root: repo_root)
    env = { 'ZEITENPLUS_ROOT' => root }
    Open3.capture2e(env, release_script, *args)
  end

  def create_fixture_repo(dir, unreleased: '', version: '0.17.0', upstream: '2026.12.1', docker_tag: upstream)
    FileUtils.mkdir_p(File.join(dir, 'engine/lib/zeitenplus'))
    File.write(File.join(dir, 'UPSTREAM_VERSION'), "#{upstream}\n")
    File.write(File.join(dir, 'Dockerfile'), "ARG UPSTREAM_TAG=#{docker_tag}\nFROM example/base:${UPSTREAM_TAG}\n")
    File.write(
      File.join(dir, 'engine/lib/zeitenplus/version.rb'),
      "# frozen_string_literal: true\n\nmodule Zeitenplus\n  VERSION = '#{version}'\nend\n"
    )
    unreleased_section = unreleased.empty? ? '' : "\n#{unreleased.strip}\n"
    File.write(
      File.join(dir, 'CHANGELOG.md'),
      <<~MARKDOWN
        # Changelog

        ## [Unreleased]
        #{unreleased_section}
        ## [#{version}] - 2026-12-08 (Lalabase #{upstream})

        ### Added

        - Initial baseline entry.
      MARKDOWN
    )
  end

  it 'keeps Zeitenplus::VERSION in strict SemVer X.Y.Z format' do
    expect(Zeitenplus::VERSION).to match(/\A(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)\z/)
  end

  it 'passes release check and emits release notes for the current repository state' do
    check_output, check_status = run_release('check')
    expect(check_status).to be_success, check_output
    expect(check_output).to include("Zeiten+ v#{Zeitenplus::VERSION}")

    notes_output, notes_status = run_release('notes', "v#{Zeitenplus::VERSION}")
    expect(notes_status).to be_success, notes_output
    expect(notes_output).to include('**Upstream compatibility:** Lalabase')

    upstream = File.read(File.join(repo_root, 'UPSTREAM_VERSION')).strip
    changelog = File.read(File.join(repo_root, 'CHANGELOG.md'))
    if changelog.match?(/^## \[#{Regexp.escape(Zeitenplus::VERSION)}\] - \d{4}-\d{2}-\d{2} \(Lalabase #{Regexp.escape(upstream)}\)$/)
      tag_output, tag_status = run_release('check', '--tag', "v#{Zeitenplus::VERSION}")
      expect(tag_status).to be_success, tag_output
    end
  end

  it 'promotes unreleased notes on prepare patch and passes tag verification' do
    Dir.mktmpdir do |dir|
      create_fixture_repo(dir, unreleased: "### Fixed\n\n- Fixed calendar spacing.")

      output, status = run_release('prepare', 'patch', '--date', '2026-12-09', root: dir)
      expect(status).to be_success, output
      expect(output).to include('Prepared release v0.17.1 (Lalabase 2026.12.1).')

      expect(File.read(File.join(dir, 'engine/lib/zeitenplus/version.rb'))).to include("VERSION = '0.17.1'")
      changelog = File.read(File.join(dir, 'CHANGELOG.md'))
      expect(changelog).to include("## [Unreleased]\n\n## [0.17.1] - 2026-12-09 (Lalabase 2026.12.1)")
      expect(changelog).to include('- Fixed calendar spacing.')

      check_out, check_status = run_release('check', '--tag', 'v0.17.1', root: dir)
      expect(check_status).to be_success, check_out
    end
  end

  it 'supports prepare patch --upstream-only when Unreleased is empty' do
    Dir.mktmpdir do |dir|
      create_fixture_repo(dir, upstream: '2027.1.0', docker_tag: '2027.1.0')

      output, status = run_release('prepare', 'patch', '--upstream-only', '--date', '2026-12-10', root: dir)
      expect(status).to be_success, output

      changelog = File.read(File.join(dir, 'CHANGELOG.md'))
      expect(changelog).to include('## [0.17.1] - 2026-12-10 (Lalabase 2027.1.0)')
      expect(changelog).to include('Updated pinned upstream Lalabase release to `2027.1.0`.')
    end
  end

  it 'refuses prepare minor when Unreleased is empty without --upstream-only' do
    Dir.mktmpdir do |dir|
      create_fixture_repo(dir)

      output, status = run_release('prepare', 'minor', root: dir)
      expect(status).not_to be_success
      expect(output).to include('## [Unreleased] in CHANGELOG.md is empty')
    end
  end

  it 'fails check when Dockerfile UPSTREAM_TAG drifts or --tag mismatches VERSION' do
    Dir.mktmpdir do |dir|
      create_fixture_repo(dir, upstream: '2026.12.1', docker_tag: '2026.12.0')

      drift_out, drift_status = run_release('check', root: dir)
      expect(drift_status).not_to be_success
      expect(drift_out).to include('ARG UPSTREAM_TAG=2026.12.0 does not match UPSTREAM_VERSION=2026.12.1')
    end

    Dir.mktmpdir do |dir|
      create_fixture_repo(dir)

      mismatch_out, mismatch_status = run_release('check', '--tag', 'v0.99.0', root: dir)
      expect(mismatch_status).not_to be_success
      expect(mismatch_out).to include('does not match Zeitenplus::VERSION')
    end
  end
end
