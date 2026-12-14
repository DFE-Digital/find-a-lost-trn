# frozen_string_literal: true

module Pii
  # Rewrites every encrypted attribute under the current key-derivation digest.
  class ReEncryptor
    BATCH_SIZE = 1_000

    # Raised for a value that decrypts to more ciphertext. It's an encryption
    # error, so it stops the run and names the cursor that skips the row, the
    # same as a value no key can read.
    class EncryptedTwice < ActiveRecord::Encryption::Errors::Decryption
    end

    # Resuming starts at that model and processes every later one in full. Each
    # batch logs the arguments to pass back.
    def initialize(resume_model: nil, resume_id: nil, logger: Rails.logger)
      if resume_model.present? && MODEL_NAMES.exclude?(resume_model)
        raise ArgumentError,
              "#{resume_model} is not one of #{MODEL_NAMES.join(", ")}"
      end
      # A cursor means nothing without the model it belongs to, and ignoring it
      # would quietly restart the conversion from the first model.
      if resume_id.present? && resume_model.blank?
        raise ArgumentError, "a resume id needs a resume model"
      end

      @resume_model = resume_model.presence
      @resume_id = resume_id.presence && parse_resume_id(resume_id)
      @logger = logger
    end

    def call
      pending_models.each { |model| re_encrypt(model) }
    end

    private

    attr_reader :logger, :resume_model, :resume_id

    # Digits only. Integer() alone accepts "0x1F" and "1_0", so a mistyped
    # cursor would resume somewhere else rather than fail.
    def parse_resume_id(id)
      return Integer(id.to_s, 10) if id.to_s.match?(/\A\d+\z/) # a plain row id

      raise ArgumentError, "the resume id #{id.inspect} isn't a row id"
    end

    def pending_models
      MODEL_NAMES.drop(first_pending_index).map(&:constantize)
    end

    def first_pending_index
      return 0 unless resume_model # a fresh run starts at the first model

      MODEL_NAMES.index(resume_model)
    end

    def re_encrypt(model)
      converted = 0
      started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      scope_for(model).find_in_batches(batch_size: BATCH_SIZE) do |records|
        convert_batch(model, records)
        converted += records.size
        log_progress(model, records.last.id, converted, started_at)
      end

      logger.info("pii:re_encrypt finished #{model.name}: #{converted} rows")
    end

    def scope_for(model)
      # Only the model the cursor names starts part way; later ones run in full
      return model.all unless model.name == resume_model && resume_id

      model.where(model.primary_key => resume_id..)
    end

    # One transaction per batch. A row that can't be read stops the run, but the
    # rows before it in the batch are kept, so the cursor it names skips that row
    # alone rather than every unconverted row back to the last logged batch. The
    # failure is raised before that row's UPDATE, so the transaction is still
    # healthy and commits.
    #
    # No index covers an encrypted column, so a converted row can't collide with
    # another and there's no duplicate to handle.
    def convert_batch(model, records)
      unreadable = nil

      model.transaction do
        records.each do |record|
          record.update_columns(plaintext_attributes(record))
        rescue ActiveRecord::Encryption::Errors::Configuration
          # Not a property of the row, so no cursor would get past it.
          raise
        rescue ActiveRecord::Encryption::Errors::Base => e
          unreadable = [record, e]
          break
        end
      end

      return unless unreadable # every row in the batch converted

      record, error = unreadable
      raise error.class,
            "#{record.class.name}##{record.id}: #{error.message.strip}. " \
              "Rows before it were saved. To skip it, resume with " \
              "pii:re_encrypt[#{model.name},#{record.id + 1}]",
            error.backtrace
    end

    # Reads every encrypted column to plaintext and writes them all back in one
    # UPDATE, which update_columns serializes under the current digest without
    # running callbacks or touching updated_at. That's what record.encrypt does
    # internally, built by hand here for three reasons.
    #
    # Rails can't read the deterministic email at all. It only attaches a
    # previous scheme to an attribute whose determinism matches, and
    # support_sha1_for_non_deterministic_encryption registers a
    # non-deterministic one, so email's plaintext has to be recovered here.
    #
    # The non-deterministic columns are read here too, rather than through the
    # model. The model's type falls back to returning the raw value when the
    # global support_unencrypted_data is true, so a value readable under neither
    # digest would come back as ciphertext and be encrypted again as plaintext.
    # Plaintext written before a column was encrypted is told apart by its
    # shape instead, as it isn't an encrypted message at all.
    #
    # And the plaintext isn't assigned to the record first, which is what
    # record.encrypt would need. Anything tracking attribute changes would then
    # read the old value through the model's type, which raises on the SHA-1
    # ciphertext in email.
    def plaintext_attributes(record)
      ENCRYPTED_ATTRIBUTES
        .fetch(record.class.name)
        .index_with { |attribute| plaintext_for(record, attribute) }
    end

    def plaintext_for(record, attribute)
      raw = record.read_attribute_before_type_cast(attribute)
      return raw if raw.nil? # NULL stays NULL, with nothing to encrypt
      # Stored before the column was encrypted, so it's already the plaintext.
      # encrypted? only parses the message and needs no key, so ciphertext under
      # a key nobody holds still reaches the readers below and stops the run.
      return raw unless ActiveRecord::Encryption.encryptor.encrypted?(raw)

      plaintext = decrypt(record.class, attribute, raw)
      check_not_encrypted_twice(record.class, attribute, plaintext)
      plaintext
    end

    def decrypt(model, attribute, raw)
      readers = readers_for(model, attribute)
      readers[:current].deserialize(raw)
    rescue ActiveRecord::Encryption::Errors::Decryption
      readers[:sha1].deserialize(raw)
    end

    # Writing back a value that decrypts to ciphertext would keep it encrypted
    # twice under the new digest, and pii:verify would go on counting it however
    # often the conversion ran. Stopping names the row instead, so it can be
    # skipped and put right by hand.
    def check_not_encrypted_twice(model, attribute, plaintext)
      # Free text can quote ciphertext, so it proves nothing there
      return unless Pii.double_encryption_possible?(model)
      # Plaintext, as it should be after one decryption
      return unless ActiveRecord::Encryption.encryptor.encrypted?(plaintext)

      raise EncryptedTwice,
            "#{attribute} decrypts to more ciphertext, so it was encrypted twice"
    end

    # A reader per digest for one column, built once per column for the whole
    # run.
    def readers_for(model, attribute)
      @readers ||= {}
      @readers[[model.name, attribute]] ||= build_readers(model, attribute)
    end

    # Both pin support_unencrypted_data false rather than inheriting it. When
    # that global is true a failed decryption hands back the raw ciphertext
    # instead of raising, so the current reader would appear to succeed and that
    # ciphertext would be encrypted again as though it were plaintext, with
    # verification then reporting the row readable.
    def build_readers(model, attribute)
      deterministic = Pii.deterministic?(model, attribute)

      key_providers(deterministic:).transform_values do |key_provider|
        ActiveRecord::Encryption::EncryptedAttributeType.new(
          scheme:
            ActiveRecord::Encryption::Scheme.new(
              deterministic:,
              key_provider:,
              support_unencrypted_data: false,
            ),
          default: model.columns_hash[attribute.to_s].default,
        )
      end
    end

    # The digest in force now, and the one that wrote the rows being converted,
    # for each kind of key. Deriving a key is expensive, so each is built once
    # for the whole run.
    #
    # The application stores key references, so each message names the derived
    # key that wrote it. The current reader finds no key by that name on a
    # SHA-1 row and raises Decryption, which is what hands the row to the SHA-1
    # reader.
    def key_providers(deterministic:)
      @key_providers ||= {}
      @key_providers[deterministic] ||= build_key_providers(deterministic:)
    end

    def build_key_providers(deterministic:)
      key = configured_key(deterministic:)

      {
        current: current_key_provider_class(deterministic:).new(key),
        sha1:
          ActiveRecord::Encryption::DerivedSecretKeyProvider.new(
            key,
            key_generator:
              ActiveRecord::Encryption::KeyGenerator.new(
                hash_digest_class: OpenSSL::Digest::SHA1,
              ),
          ),
      }
    end

    # The config's getters raise Errors::Configuration themselves when a key
    # is missing, so a run without keys fails before converting any row.
    def configured_key(deterministic:)
      config = ActiveRecord::Encryption.config
      deterministic ? config.deterministic_key : config.primary_key
    end

    # DeterministicKeyProvider takes no key_generator, so the deterministic
    # SHA-1 derivation goes through its parent. For a single key the two are
    # equivalent, and deterministic keys can't be rotated, so there's only ever
    # one.
    def current_key_provider_class(deterministic:)
      if deterministic
        ActiveRecord::Encryption::DeterministicKeyProvider
      else
        ActiveRecord::Encryption::DerivedSecretKeyProvider
      end
    end

    def log_progress(model, last_id, converted, started_at)
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at

      logger.info(
        "pii:re_encrypt converted=#{converted} elapsed=#{elapsed.round}s " \
          "rate=#{(converted / [elapsed, 1].max).round}/s " \
          "resume with pii:re_encrypt[#{model.name},#{last_id}]",
      )
    end
  end
end
