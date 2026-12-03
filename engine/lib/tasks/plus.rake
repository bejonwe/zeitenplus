# frozen_string_literal: true

# R9: grant and revoke the organisation admin write permission of one personal
# access token. The grant is a plus_ table, so the core token page is untouched.
#
#   bin/rails 'plus:tokens:grant_admin[<token uuid>]'
#   bin/rails 'plus:tokens:revoke_admin[<token uuid>]'
#   bin/rails 'plus:tokens:list'
namespace :plus do
  namespace :tokens do
    desc 'Grant organisation admin writes to a personal access token id'
    task :grant_admin, [:token_id] => :environment do |_task, args|
      token = PersonalAccessToken.find(args[:token_id])
      LalabasePlus::Permissions.grant_admin!(token)
      puts "admin_writes granted to token #{token.id} (#{token.name})"
    rescue ActiveRecord::RecordNotFound
      abort "no token with id #{args[:token_id]}"
    rescue ArgumentError => e
      abort e.message
    end

    desc 'Revoke organisation admin writes from a personal access token id'
    task :revoke_admin, [:token_id] => :environment do |_task, args|
      token = PersonalAccessToken.find(args[:token_id])
      LalabasePlus::Permissions.revoke_admin!(token)
      puts "admin_writes revoked from token #{token.id} (#{token.name})"
    rescue ActiveRecord::RecordNotFound
      abort "no token with id #{args[:token_id]}"
    end

    desc 'List the tokens that hold organisation admin writes'
    task list: :environment do
      rows = LalabasePlus::TokenPermission.where(admin_writes: true).includes(:personal_access_token)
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
end
