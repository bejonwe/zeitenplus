# frozen_string_literal: true

require_relative 'engine_helper'
require 'yaml'

RSpec.describe 'GitHub Actions workflows' do
  let(:repo_root) { File.expand_path('..', File.realpath(Zeitenplus::Engine.root)) }
  let(:workflows_dir) { File.join(repo_root, '.github/workflows') }

  def load_workflow(name)
    YAML.safe_load(File.read(File.join(workflows_dir, name)))
  end

  it 'parses every workflow file as valid YAML with triggers and jobs' do
    files = Dir.glob(File.join(workflows_dir, '*.yml')).sort
    expect(files).not_to be_empty

    files.each do |path|
      config = YAML.safe_load(File.read(path))
      expect(config).to be_a(Hash), path
      expect(config['on'] || config[true]).to be_a(Hash), path
      expect(config['jobs']).to be_a(Hash).and(be_present), path
    end
  end

  describe 'upstream-upgrade.yml' do
    let(:workflow) { load_workflow('upstream-upgrade.yml') }
    let(:steps) { workflow.dig('jobs', 'check-upgrade', 'steps') }
    let(:resolve_step) { steps.find { |step| step['name'] == 'Resolve target upstream tag' } }
    let(:open_pr_step) { steps.find { |step| step['name'] == 'Open upgrade pull request' } }

    it 'grants contents, pull-requests, and actions write permissions' do
      expect(workflow['permissions']).to include(
        'contents' => 'write',
        'pull-requests' => 'write',
        'actions' => 'write'
      )
    end

    it 'checks for an open PR before committing or pushing and never uses bare --force' do
      script = open_pr_step.fetch('run')

      pr_check_idx = script.index('gh pr list --head')
      release_check_idx = script.index('./script/release check')
      commit_idx = script.index('git commit')
      push_idx = script.index('git push')

      expect(pr_check_idx).to be_present
      expect(release_check_idx).to be_present
      expect(commit_idx).to be_present
      expect(push_idx).to be_present

      expect(pr_check_idx).to be < commit_idx
      expect(pr_check_idx).to be < push_idx
      expect(release_check_idx).to be < commit_idx

      expect(script).to include('--force-with-lease')
      expect(script).not_to match(/git push --force(?:\s|$)/)
    end

    it 'dispatches ci.yml via workflow_dispatch when UPGRADE_BOT_TOKEN is absent' do
      script = open_pr_step.fetch('run')

      expect(open_pr_step.fetch('env')).to include('HAS_BOT_TOKEN' => "${{ secrets.UPGRADE_BOT_TOKEN != '' }}")
      expect(script).to include('gh workflow run ci.yml --ref "${BRANCH}" -f full_guards=true')
    end

    it 'guards automatic upstream discovery against downgrades' do
      script = resolve_step.fetch('run')

      expect(script).to include('sort -V')
      expect(script).to include('refusing automatic downgrade')
    end
  end

  describe 'ci.yml' do
    let(:workflow) { load_workflow('ci.yml') }
    let(:publish_job) { workflow.dig('jobs', 'publish') }

    it 'gates publish on changes and restricts publishing to main and v* release tags' do
      expect(publish_job['needs']).to include('changes', 'engine', 'guards-full', 'docker-check')
      expect(publish_job['if']).to include('needs.changes.result')
      expect(publish_job['if']).to include('refs/heads/main')
      expect(publish_job['if']).to include("startsWith(github.ref, 'refs/tags/v')")
    end
  end

  describe 'release.yml' do
    let(:workflow) { load_workflow('release.yml') }

    it 'serializes release runs per ref with concurrency' do
      expect(workflow['concurrency']).to include(
        'group' => 'release-${{ github.ref }}',
        'cancel-in-progress' => false
      )
    end
  end
end
