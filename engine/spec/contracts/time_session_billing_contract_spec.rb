# frozen_string_literal: true

require_relative '../engine_helper'

# The core surfaces Zeitenplus::TimeSessions::Billing (REST
# POST /api/plus/v1/time_sessions/bill, MCP+ bill_time_sessions) builds on. The
# rule writes only through core primitives and mirrors the web's rights; if
# upstream renames a column, drops the unique invoice index, changes an actor's
# signature or loosens the web's gate, this spec fails before billing drifts.
RSpec.describe 'core time session billing surface' do
  let(:organisation) { create(:organisation) }
  let(:project) { create_plus_project(organisation: organisation) }
  let(:admin) { create_plus_admin(organisation: organisation) }

  after { ActsAsTenant.current_tenant = nil }

  def core_source(path)
    File.read(Rails.root.join(path))
  end

  def in_org(&block)
    ActsAsTenant.with_tenant(organisation, &block)
  end

  def keyword_parameters(klass, method = :initialize)
    klass.instance_method(method).parameters.select { |kind, _| kind == :keyreq }.map(&:last)
  end

  describe 'the tables' do
    it 'has the Abrechnung columns the rule reads and writes' do
      expect(TimeSessionGroup.column_names).to include(
        'id', 'organisation_id', 'name', 'creator_id', 'billed', 'billed_at', 'invoice_number'
      )
    end

    it 'keeps one invoice number per organisation in a unique partial index' do
      index = ActiveRecord::Base.connection.indexes('time_session_groups').find do |entry|
        entry.columns == %w[organisation_id invoice_number]
      end

      expect(index).not_to be_nil
      expect(index.unique).to be(true)
      expect(index.where).to include('invoice_number IS NOT NULL')
    end

    it 'has the entry columns the rule reads and the row answers' do
      expect(TimeSession.column_names).to include(
        'id', 'organisation_id', 'project_id', 'creator_id', 'duration', 'billed', 'billed_at',
        'invoice_number', 'time_session_group_id', 'deleted_at'
      )
    end

    it 'hides soft-deleted entries in the default scope, also without a tenant (sessions_not_found counts them)' do
      sql = ActsAsTenant.without_tenant { TimeSession.all.to_sql }

      expect(sql).to match(/"time_sessions"\."deleted_at" IS NULL/)
    end

    it 'links entries and Abrechnungen both ways and keeps both tenant-scoped' do
      expect(TimeSession.reflect_on_association(:time_session_group)&.macro).to eq(:belongs_to)
      expect(TimeSessionGroup.reflect_on_association(:time_sessions)&.macro).to eq(:has_many)
      expect(TimeSession.scoped_by_tenant?).to be(true)
      expect(TimeSessionGroup.scoped_by_tenant?).to be(true)
    end

    it 'tracks activities on an Abrechnung through Trackable commit callbacks' do
      expect(TimeSessionGroup).to include(Trackable)
      expect(core_source('app/models/concerns/trackable.rb')).to include('after_create_commit :track_created')
    end
  end

  describe 'the write primitives' do
    it 'keeps the assigner signature and its two billed guards' do
      expect(TimeSessionGroupAssigner.method(:call).parameters).to include(%i[keyreq sessions], %i[keyreq group])

      source = core_source('app/services/time_session_group_assigner.rb')
      expect(source).to include('code: :group_billed', 'code: :sessions_billed')
    end

    it 'keeps mark_as_billed writing the group and every entry in it' do
      expect(TimeSessionGroupBillingService.method(:mark_as_billed).parameters).to include(
        %i[req group], %i[keyreq invoice_number], %i[key billed_at]
      )

      session = create_plus_time_session(project: project, creator: admin, duration: 20)
      group = in_org { create(:time_session_group, organisation: organisation, creator: admin) }
      in_org do
        TimeSession.where(id: session.id).update_all(time_session_group_id: group.id)
        TimeSessionGroupBillingService.mark_as_billed(group, invoice_number: 'RE-C', billed_at: Date.new(2026, 12, 15))
      end

      stored = in_org { TimeSession.where(id: session.id).pick(:billed, :invoice_number, :billed_at) }
      expect(stored.first(2)).to eq([true, 'RE-C'])
      expect(stored.last.to_date).to eq(Date.new(2026, 12, 15))
      expect(group.reload).to have_attributes(billed: true, invoice_number: 'RE-C')
    end

    it 'keeps the three actor signatures the rule calls' do
      expect(keyword_parameters(Actors::AssignTimeSessionsToGroup)).to contain_exactly(:sessions, :group, :current_user)
      expect(keyword_parameters(Actors::CreateGroupAndAssignTimeSessions)).to contain_exactly(
        :sessions, :name, :organisation, :current_user
      )
      expect(keyword_parameters(Actors::UpdateTimeSessionGroupBilling)).to contain_exactly(:group, :params, :current_user)
    end

    it 'bills through UpdateTimeSessionGroupBilling on a billed: true transition' do
      source = core_source('app/services/actors/update_time_session_group_billing.rb')

      expect(source).to include('TimeSessionGroupBillingService.mark_as_billed(')
      expect(source).to include('invoice_number: @params[:invoice_number]')
      expect(source).to include('billed_at: @params[:billed_at].presence || Time.current')
    end

    it "runs an actor's perform in a transaction that joins the caller's (a failure must be raised)" do
      source = core_source('app/services/actors/base_actor.rb')

      expect(source).to include('ActiveRecord::Base.transaction { perform }')
      expect(source).not_to include('requires_new')
      expect(Actors::BaseActor::Result.instance_methods).to include(:success?, :code, :resource)
    end
  end

  describe 'the rights the rule mirrors' do
    let(:finance) do
      user = create(:user)
      in_org do
        role = create(:role, organisation: organisation, title: 'Finance')
        create(:membership, user: user, organisation: organisation, role: role, active: true)
      end
      user
    end
    let(:member) { create_plus_actor(organisation: organisation) }

    it 'lets admins and Finance mark an Abrechnung billed or create one, and nobody else' do
      group = in_org { create(:time_session_group, organisation: organisation, creator: admin) }

      in_org do
        expect(TimeSessionGroupPolicy.new(admin, group).mark_as_billed?).to be(true)
        expect(TimeSessionGroupPolicy.new(finance, group).mark_as_billed?).to be(true)
        expect(TimeSessionGroupPolicy.new(member, group).mark_as_billed?).to be(false)

        expect(TimeSessionGroupPolicy.new(admin, TimeSessionGroup).create?).to be(true)
        expect(TimeSessionGroupPolicy.new(finance, TimeSessionGroup).create?).to be(true)
        expect(TimeSessionGroupPolicy.new(member, TimeSessionGroup).create?).to be(false)
      end
    end

    it 'keeps the web bulk assign gate: index?, the policy scope, and only own entries for non-admins' do
      source = core_source('app/controllers/organisations/time_sessions_controller.rb')
      gate = source[/def bulk_assign_group\b.*?\n  end\n/m]

      expect(gate).to include('authorize TimeSession, :index?')
      expect(gate).to include('policy_scope(TimeSession).where(id: params[:time_session_ids])')
      expect(gate).to include('current_user.account_admin_in?(current_organisation)')
      expect(gate).to include('sessions.where.not(creator: current_user).any?')
    end

    it 'answers the admin question and the profile time zone on the user' do
      expect(User.instance_method(:account_admin_in?).arity).to eq(1)
      expect(admin.time_zone).to be_a(ActiveSupport::TimeZone)
    end
  end

  describe 'the reach and ids' do
    it 'asks the token reach per project and normalises ids like core' do
      expect(PersonalAccessToken::Reach.instance_method(:project_id?).arity).to eq(2)
      expect(Lalabase::Uuid.dashed(' 0F4E2C8A1B3D4E5F8A9B0C1D2E3F4A5B ')).to eq('0f4e2c8a-1b3d-4e5f-8a9b-0c1d2e3f4a5b')
      expect(Lalabase::Uuid.dashed('no uuid')).to be_nil
    end
  end

  describe 'the row' do
    it 'leaves invoice_number and billing_id to the plus row (core row has neither)' do
      session = create_plus_time_session(project: project, creator: admin, duration: 20)
      core = in_org { TimeSessions::Serializer.row(TimeSession.find(session.id)) }

      expect(core.keys).not_to include(:invoice_number, :billing_id)
      expect(core).to include(:billed, :billed_at)
    end
  end
end
