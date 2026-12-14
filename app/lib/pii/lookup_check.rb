# frozen_string_literal: true

module Pii
  # Reads one random row of each encrypted model the way the application does,
  # through the model's own types, and looks a TRN request up by its own email.
  # It's the quick check either side of a conversion, run where a console
  # would refuse to show decrypted values, and it prints only whether each
  # step worked, never the values.
  #
  # Verification is the thorough check. This one proves the application's own
  # read and lookup paths, which verification deliberately avoids.
  class LookupCheck
    def initialize(logger: Rails.logger)
      @logger = logger
    end

    # Whether every check passed.
    def call
      MODEL_NAMES.map { |name| check(name.constantize) }.all?
    end

    private

    attr_reader :logger

    def check(model)
      record = sample_for(model)
      return nothing_to_check(model) unless record # an empty table can't fail

      results = { reads: reads?(record) }
      if DETERMINISTIC_ATTRIBUTES.key?(model.name)
        results[:finds_by_email] = results[:reads] && finds_itself?(record)
      end

      logger.info(
        "pii:check_lookups #{model.name}: " +
          results.map { |name, passed| "#{name}=#{passed}" }.join(" "),
      )
      results.values.all?
    end

    def nothing_to_check(model)
      logger.info("pii:check_lookups #{model.name}: no rows to check")
      true
    end

    # A row with the first encrypted attribute set, which for TrnRequest is the
    # email the lookup needs.
    def sample_for(model)
      first_attribute = ENCRYPTED_ATTRIBUTES.fetch(model.name).first

      model.where.not(first_attribute => nil).order("RANDOM()").first
    end

    def reads?(record)
      ENCRYPTED_ATTRIBUTES
        .fetch(record.class.name)
        .each { |attribute| record.public_send(attribute) }
      true
    rescue ActiveRecord::Encryption::Errors::Configuration
      # Not a property of the row, so reporting it as one would mislead.
      raise
    rescue ActiveRecord::Encryption::Errors::Base
      false
    end

    def finds_itself?(record)
      record.class.where(email: record.email, id: record.id).exists?
    end
  end
end
