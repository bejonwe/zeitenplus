# frozen_string_literal: true

require_relative '../engine_helper'

# The contract behind the S7.1 Tier A hook: as long as every core time-entry
# write still goes through `TimeSession#save`, the included concern sees it. If
# upstream routes a duration change around the model (a bulk `update_all`), the
# span would silently go stale; this spec fails instead.
RSpec.describe 'core time session write paths' do
  def core_source(path)
    File.read(Rails.root.join(path))
  end

  def ruby_files
    Dir[Rails.root.join('{app,lib}/**/*.rb')]
  end

  def update_all_arguments(source)
    with_parentheses = source.scan(/update_all\s*\((.*?)\)/m).flatten
    without_parentheses = source.scan(/update_all\s+([^\n(][^\n]*)/).flatten

    with_parentheses + without_parentheses
  end

  it 'has the columns the span rules read on the core model' do
    expect(TimeSession.column_names).to include('duration', 'occurred_on', 'deleted_at')
    expect(TimeSession.column_names).not_to include('start_time', 'end_time')
  end

  it 'has the sidecar table, primary key, columns and cascading foreign key' do
    span = LalabasePlus::TimeSessionSpan

    expect(span.table_name).to eq('plus_time_session_spans')
    expect(span.primary_key).to eq('time_session_id')
    expect(span.column_names).to include('time_session_id', 'start_time', 'end_time',
                                         'created_at', 'updated_at')

    foreign_keys = ActiveRecord::Base.connection.foreign_keys(span.table_name)
    foreign_key = foreign_keys.find { |key| key.to_table == 'time_sessions' }
    expect(foreign_key).not_to be_nil
    expect(foreign_key.on_delete).to eq(:cascade)
  end

  it 'installs the Tier A callback on the core model' do
    expect(TimeSession).to include(LalabasePlus::TimeSessionSpanCallbacks)
    expect(TimeSession.send(:_save_callbacks).map(&:filter)).to include(:plus_sync_time_session_span)
  end

  it 'saves the web form through Actors::SaveTimeSession' do
    path = 'app/controllers/organisations/time_sessions_controller.rb'
    calls = core_source(path).scan('Actors::SaveTimeSession.call').size

    expect(calls).to be >= 2
  end

  it 'saves the core REST booking through TimeSessions::Booking into the actor' do
    controller = core_source('app/controllers/api/v1/time_sessions_controller.rb')
    booking = core_source('app/services/time_sessions/booking.rb')

    expect(controller).to include('TimeSessions::Booking.parse')
    expect(controller).to include('booking.save(session)')
    expect(booking).to include('Actors::SaveTimeSession.call')
  end

  it 'saves the core MCP booking through the same rule object' do
    tool = core_source('app/services/lalabase/tools/create_time_session.rb')

    expect(tool).to include('TimeSessions::Booking.parse')
    expect(tool).to include('booking.save(session)')
  end

  it 'saves the actor through TimeSession#save' do
    expect(core_source('app/services/actors/save_time_session.rb'))
      .to include('@time_session.save!')
  end

  it 'changes a billing membership through the model, not update_all' do
    service = core_source('app/services/time_session_group_billing_service.rb')

    expect(service.scan('time_session.update!').size).to be >= 2
  end

  it 'never changes a time entry duration through update_all' do
    offenders = ruby_files.filter_map do |file|
      source = File.read(file)
      next unless source.match?(/TimeSession|time_sessions/)

      arguments = update_all_arguments(source)
      next if arguments.none? { |args| args.match?(/\b(duration|occurred_on)\b/) }

      Pathname.new(file).relative_path_from(Pathname.new(Rails.root)).to_s
    end

    expect(offenders).to be_empty
  end
end
