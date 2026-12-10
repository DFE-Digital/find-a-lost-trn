# frozen_string_literal: true

# Rewrites the application's encrypted data under SHA-256 key derivation, checks
# it, and goes once every row reads without the SHA-1 fallback.
module Pii
  # Every encrypted column in the application, including the two the console1984
  # and audits1984 gems declare. The set is fixed, so it is named here rather
  # than rediscovered on each run, and the conversion and the check that gates
  # it agree by construction.
  #
  # spec/config/encryption_spec.rb asserts these still match what the models
  # declare, so an attribute added, or its determinism changed, can't drift out
  # of scope unnoticed.
  #
  # The order is the order the conversion runs in: the two small console tables
  # first, then trn_requests, the largest, so the log ends on the table users
  # depend on.
  ENCRYPTED_ATTRIBUTES = {
    "Audits1984::Audit" => %i[notes],
    "Console1984::Command" => %i[statements],
    "TrnRequest" => %i[
      email
      first_name
      last_name
      ni_number
      previous_first_name
      previous_last_name
    ],
  }.freeze

  # The only ones with no SHA-1 fallback, since Rails attaches one only to
  # non-deterministic attributes. The conversion still reads every column by
  # hand, for the reasons ReEncryptor#plaintext_attributes gives.
  DETERMINISTIC_ATTRIBUTES = { "TrnRequest" => %i[email] }.freeze

  MODEL_NAMES = ENCRYPTED_ATTRIBUTES.keys.freeze

  # Console commands and audit notes are text people typed, which can quote
  # ciphertext copied from a column. A value there that decrypts to ciphertext
  # isn't evidence it was encrypted twice, so only the other models are checked
  # for that.
  FREE_TEXT_MODELS = %w[Audits1984::Audit Console1984::Command].freeze

  def self.deterministic?(model, attribute)
    DETERMINISTIC_ATTRIBUTES.fetch(model.name, []).include?(attribute)
  end

  def self.double_encryption_possible?(model)
    FREE_TEXT_MODELS.exclude?(model.name)
  end

  # The tasks run detached, with stdout redirected to a log file that is the
  # only sign of progress. Ruby buffers redirected output, so without sync the
  # log arrives in bursts of several kilobytes and a running conversion looks
  # stalled.
  def self.task_logger
    $stdout.sync = true
    Logger.new($stdout)
  end
end
