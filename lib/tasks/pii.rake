# frozen_string_literal: true
namespace :pii do
  desc "Rewrite every encrypted attribute under the current key-derivation digest"
  task :re_encrypt, %i[resume_model resume_id] => :environment do |_task, args|
    Pii::ReEncryptor.new(
      resume_model: args[:resume_model],
      resume_id: args[:resume_id],
      logger: Pii.task_logger,
    ).call
  end

  desc "Report values that can't be read under the current key-derivation digest alone"
  task verify: :environment do
    unreadable = Pii::Verifier.new(logger: Pii.task_logger).call

    if unreadable.positive?
      abort("pii:verify found #{unreadable} unreadable attributes")
    end
  end

  desc "Read one row of each encrypted model and look a TRN request up by email"
  task check_lookups: :environment do
    passed = Pii::LookupCheck.new(logger: Pii.task_logger).call

    abort("pii:check_lookups found a failure") unless passed
  end
end
