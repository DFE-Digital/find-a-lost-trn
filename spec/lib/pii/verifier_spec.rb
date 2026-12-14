# frozen_string_literal: true
require "rails_helper"

RSpec.describe Pii::Verifier do
  subject(:verifier) { described_class.new(logger: Logger.new(log)) }

  let(:log) { StringIO.new }

  describe "#call" do
    context "when every row was written under the current digest" do
      it "counts nothing" do
        create(:trn_request, :has_ni_number, :has_previous_name)
        create(:console1984_command)
        create(:audits1984_audit)

        expect(verifier.call).to be_zero
      end
    end

    context "when the deterministic email still holds SHA-1 ciphertext" do
      it "counts it and names it in the log" do
        trn_request = create(:trn_request)
        write_under_sha1(trn_request, :email, trn_request.email)

        aggregate_failures do
          expect(verifier.call).to eq 1
          expect(log.string).to include "TrnRequest##{trn_request.id}.email"
        end
      end
    end

    # The model's own type has a SHA-1 fallback while
    # support_sha1_for_non_deterministic_encryption is set, so it reads these
    # rows happily. Verification has to see them anyway, because they become
    # unreadable the moment that setting is removed.
    context "when a non-deterministic column still holds SHA-1 ciphertext" do
      it "counts it even though the application can still read it" do
        trn_request = create(:trn_request, :has_ni_number)
        write_under_sha1(trn_request, :ni_number, "QQ123456C")

        aggregate_failures do
          expect(trn_request.reload.ni_number).to eq "QQ123456C"
          expect(verifier.call).to eq 1
        end
      end
    end

    # It decrypts cleanly under SHA-256, so only checking the result catches it.
    context "when a value was encrypted twice" do
      it "counts it" do
        trn_request = create(:trn_request)
        trn_request.update_column(
          :first_name,
          TrnRequest.type_for_attribute(:first_name).serialize("Kevin"),
        )

        aggregate_failures do
          expect(verifier.call).to eq 1
          expect(log.string).to include "TrnRequest##{trn_request.id}.first_name"
        end
      end
    end

    # The application can't read plaintext either, so it fails until converted.
    context "when a value was stored before the column was encrypted" do
      it "counts it until the re-encryptor has run" do
        trn_request = create(:trn_request)
        write_raw(trn_request, :email, "legacy@example.com")

        aggregate_failures do
          expect(verifier.call).to eq 1
          Pii::ReEncryptor.new(logger: Logger.new(File::NULL)).call
          expect(verifier.call).to be_zero
        end
      end
    end

    context "when the re-encryptor has run" do
      it "counts nothing" do
        trn_request = create(:trn_request)
        command = create(:console1984_command)
        write_under_sha1(trn_request, :email, trn_request.email)
        write_under_sha1(command, :statements, command.statements)

        Pii::ReEncryptor.new(logger: Logger.new(File::NULL)).call

        expect(verifier.call).to be_zero
      end
    end

    # TrnRequest is last in the model order. A sample shared across models
    # would report its count and never any of its ids.
    context "when an earlier model has more failures than the sample holds" do
      it "still names the later models in the log" do
        stub_const("#{described_class}::SAMPLE_LIMIT", 2)
        3.times do
          write_under_sha1(
            create(:console1984_command),
            :statements,
            "TrnRequest.count",
          )
        end
        trn_request = create(:trn_request)
        write_under_sha1(trn_request, :email, trn_request.email)

        aggregate_failures do
          expect(verifier.call).to eq 4
          expect(log.string).to include "TrnRequest##{trn_request.id}.email"
        end
      end
    end

    context "with unreadable rows in more than one model" do
      it "sums the counts across all of them" do
        write_under_sha1(create(:audits1984_audit), :notes, "Checked")
        write_under_sha1(create(:console1984_command), :statements, "1 + 1")
        write_under_sha1(create(:trn_request), :last_name, "Smith")

        expect(verifier.call).to eq 3
      end
    end

    # handle_deserialize_error returns the raw ciphertext instead of raising
    # when support_unencrypted_data is true, and Scheme inherits that from the
    # global unless the scheme pins it. Inheriting a true would report every row
    # readable and take the check in front of dropping the fallback silently
    # green.
    context "when support_unencrypted_data is enabled globally" do
      it "still counts a SHA-1 row" do
        trn_request = create(:trn_request)
        write_under_sha1(trn_request, :email, "legacy@example.com")
        allow(ActiveRecord::Encryption.config).to receive(
          :support_unencrypted_data,
        ).and_return(true)

        expect(verifier.call).to be_positive
      end

      # Console commands skip the double-encryption check, so the pin is all
      # that stops a SHA-1 value reading as fine.
      it "still counts a SHA-1 console command" do
        write_under_sha1(create(:console1984_command), :statements, "1 + 1")
        allow(ActiveRecord::Encryption.config).to receive(
          :support_unencrypted_data,
        ).and_return(true)

        expect(verifier.call).to eq 1
      end
    end

    # A missing key isn't a property of any row. Reported as unreadable rows it
    # would look like mass corruption and point at a restore.
    context "when the encryption configuration is broken" do
      it "raises rather than reporting every row unreadable" do
        create(:trn_request)
        allow(ActiveRecord::Encryption.config).to receive(
          :deterministic_key,
        ).and_raise(
          ActiveRecord::Encryption::Errors::Configuration,
          "Missing Active Record encryption credential",
        )

        expect { verifier.call }.to raise_error(
          ActiveRecord::Encryption::Errors::Configuration,
          /Missing Active Record encryption credential/,
        )
      end
    end

    # People type console commands, and one can quote ciphertext copied from a
    # column, which is text rather than a second layer of encryption.
    context "when a console command quotes ciphertext" do
      it "counts nothing" do
        quoted = TrnRequest.type_for_attribute(:first_name).serialize("Kevin")
        create(:console1984_command, statements: quoted)

        expect(verifier.call).to be_zero
      end
    end

    context "when an encrypted column is NULL" do
      it "doesn't count it" do
        create(:trn_request, ni_number: nil, previous_first_name: nil)

        expect(verifier.call).to be_zero
      end
    end
  end
end
