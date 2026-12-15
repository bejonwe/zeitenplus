# frozen_string_literal: true

# R9: grant and revoke the organisation admin write permission of one personal
# access token. The grant is a plus_ table, so the core token page is untouched.
#
#   bin/rails 'plus:tokens:grant_admin[<token uuid>]'
#   bin/rails 'plus:tokens:revoke_admin[<token uuid>]'
#   bin/rails 'plus:tokens:list'
#
# S7.3: fill plus_time_session_spans from a leading `HH:MM–HH:MM · ` in the
# description, only when the range equals the entry's duration. Dry run unless
# the second argument is 1; a second apply is a no-op.
#
#   bin/rails 'plus:time_sessions:backfill_spans'
#   bin/rails 'plus:time_sessions:backfill_spans[<organisation uuid>]'
#   bin/rails 'plus:time_sessions:backfill_spans[<organisation uuid>,1]'
namespace :plus do
  namespace :tokens do
    desc 'Grant organisation admin writes to a personal access token id'
    task :grant_admin, [:token_id] => :environment do |_task, args|
      token = PersonalAccessToken.find(args[:token_id])
      Zeitenplus::Permissions.grant_admin!(token)
      puts "admin_writes granted to token #{token.id} (#{token.name})"
    rescue ActiveRecord::RecordNotFound
      abort "no token with id #{args[:token_id]}"
    rescue ArgumentError => e
      abort e.message
    end

    desc 'Revoke organisation admin writes from a personal access token id'
    task :revoke_admin, [:token_id] => :environment do |_task, args|
      token = PersonalAccessToken.find(args[:token_id])
      Zeitenplus::Permissions.revoke_admin!(token)
      puts "admin_writes revoked from token #{token.id} (#{token.name})"
    rescue ActiveRecord::RecordNotFound
      abort "no token with id #{args[:token_id]}"
    end

    desc 'List the tokens that hold organisation admin writes'
    task list: :environment do
      rows = Zeitenplus::TokenPermission.where(admin_writes: true).includes(:personal_access_token)
      if rows.empty?
        puts 'no token holds admin_writes'
      else
        rows.each do |permission|
          token = permission.personal_access_token
          puts "#{token.id}\t#{token.name}\t#{token.user.email}"
        end
      end
    end
  end

  namespace :time_sessions do
    desc 'Backfill start/end spans from a leading HH:MM-HH:MM prefix in the description'
    task :backfill_spans, %i[organisation_id apply] => :environment do |_task, args|
      apply = args[:apply].to_s == '1'
      result = Zeitenplus::TimeSessions::SpanBackfill.new(
        organisation_id: args[:organisation_id],
        apply: apply
      ).call

      puts "scanned: #{result.scanned}"
      puts "matched: #{result.matched}"
      puts "mismatched: #{result.mismatched}"
      puts "unparsed: #{result.unparsed}"
      puts "already has span: #{result.already_has_span}"
      if result.applied
        puts "spans created: #{result.created}"
      else
        puts 'spans created: 0 (dry run; pass apply=1 to write)'
      end
    rescue Zeitenplus::TimeSessions::SpanBackfill::InvalidOrganisationId,
           Zeitenplus::TimeSessions::SpanBackfill::OrganisationNotFound => e
      abort e.message
    end
  end
end

namespace :zeitenplus do
  namespace :db do
    desc 'Move legacy zeitenplus versions from schema_migrations to plus_schema_migrations'
    task reconcile_legacy_versions: :environment do
      next unless defined?(Zeitenplus) && Zeitenplus.enabled?

      Zeitenplus::Boot.reconcile_legacy_versions!
    end

    desc 'Run pending zeitenplus engine migrations'
    task migrate: :environment do
      next unless defined?(Zeitenplus) && Zeitenplus.enabled?

      Zeitenplus::Boot.migrate!
    end
  end
end

Rake::Task['db:migrate'].enhance(['zeitenplus:db:reconcile_legacy_versions']) if Rake::Task.task_defined?('db:migrate')

if Rake::Task.task_defined?('db:prepare')
  Rake::Task['db:prepare'].enhance(['zeitenplus:db:reconcile_legacy_versions']) do
    Rake::Task['zeitenplus:db:migrate'].invoke
  end
end
