# frozen_string_literal: true

namespace :dummy do
  desc 'Create this dummy app\'s database and load Community Engine\'s own schema into it (no copy of the schema is kept here)'
  task prepare: :environment do
    schema = File.join(Gem.loaded_specs.fetch('better_together').full_gem_path, 'spec/dummy/db/schema.rb')
    abort "Community Engine's schema was not found at #{schema}" unless File.exist?(schema)

    ENV['SCHEMA'] = schema
    Rake::Task['db:create'].invoke
    Rake::Task['db:schema:load'].invoke
  end
end

namespace :dummy do
  desc 'Seed a host platform, a steward and a buyer (development only)'
  task seed: :environment do
    abort 'dummy:seed is for development only' unless Rails.env.development?

    # db:seed rebuilds the host platform with clear: true, which a platform that already has members would refuse.
    Rake::Task['db:seed'].invoke unless BetterTogether::Platform.exists?(host: true)
    platform = BetterTogether::Platform.find_by!(host: true)
    platform.update!(privacy: 'public', requires_invitation: false)
    BetterTogether::Wizard.find_by(identifier: 'host_setup')&.mark_completed

    { 'steward@example.test' => 'Dev Steward', 'buyer@example.test' => 'Dev Buyer' }.each do |email, name|
      user = BetterTogether::User.find_or_initialize_by(email:)
      next unless user.new_record?

      user.assign_attributes(password: ENV.fetch('DUMMY_PASSWORD', 'SecureTest123!@#'), confirmed_at: Time.zone.now)
      user.build_person(name:, identifier: email.split('@').first)
      user.save!
    end

    steward = BetterTogether::User.find_by!(email: 'steward@example.test').person
    role = BetterTogether::Role.find_by!(identifier: 'platform_steward')
    platform.person_platform_memberships.find_or_create_by!(member: steward, role:) { |m| m.status = 'active' }

    puts "Seeded #{platform.name}: steward@example.test and buyer@example.test (password in DUMMY_PASSWORD or the default)"
  end
end
