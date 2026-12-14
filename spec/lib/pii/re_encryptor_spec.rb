# frozen_string_literal: true
require "rails_helper"

RSpec.describe Pii::ReEncryptor do
  subject(:re_encryptor) { described_class.new(logger: Logger.new(File::NULL)) }

  describe "#call" do
    context "when rows were written under SHA-1" do
      it "makes every encrypted attribute of a TRN request readable under SHA-256 alone" do
        trn_request = create(:trn_request, :has_ni_number, :has_previous_name)
        attributes = Pii::ENCRYPTED_ATTRIBUTES.fetch("TrnRequest")
        plaintext = attributes.index_with { |a| trn_request.public_send(a) }
        plaintext.each do |attribute, value|
          write_under_sha1(trn_request, attribute, value)
        end

        re_encryptor.call

        aggregate_failures do
          plaintext.each do |attribute, value|
            expect(readable_under_sha256?(trn_request, attribute)).to be(true),
            "expected #{attribute} readable"
            expect(trn_request.reload.public_send(attribute)).to eq value
          end
        end
      end

      it "finds a converted TRN request by its email" do
        trn_request = create(:trn_request, email: "kevin@example.com")
        write_under_sha1(trn_request, :email, "kevin@example.com")

        re_encryptor.call

        expect(TrnRequest.where(email: "kevin@example.com")).to contain_exactly(
          trn_request,
        )
      end

      it "converts console commands and their audits" do
        command = create(:console1984_command, statements: "TrnRequest.count")
        audit = create(:audits1984_audit, notes: "Checked the session")
        write_under_sha1(command, :statements, "TrnRequest.count")
        write_under_sha1(audit, :notes, "Checked the session")

        re_encryptor.call

        aggregate_failures do
          expect(readable_under_sha256?(command, :statements)).to be true
          expect(readable_under_sha256?(audit, :notes)).to be true
          expect(command.reload.statements).to eq "TrnRequest.count"
          expect(audit.reload.notes).to eq "Checked the session"
        end
      end

      it "spans more than one batch" do
        stub_const("#{described_class}::BATCH_SIZE", 2)
        trn_requests = create_list(:trn_request, 5)
        trn_requests.each do |trn_request|
          write_under_sha1(trn_request, :email, trn_request.email)
        end

        re_encryptor.call

        expect(trn_requests).to all(
          satisfy { |trn_request| readable_under_sha256?(trn_request, :email) },
        )
      end
    end

    context "when a row was already converted" do
      it "leaves the value unchanged" do
        trn_request = create(:trn_request, email: "converted@example.com")

        expect { re_encryptor.call }.not_to(change { trn_request.reload.email })
      end

      it "doesn't touch updated_at" do
        trn_request = create(:trn_request)
        trn_request.update_column(:updated_at, 3.days.ago)

        expect { re_encryptor.call }.not_to(
          change { trn_request.reload.updated_at },
        )
      end
    end

    # Encryption was added to these columns after rows already existed, so some
    # environments could still hold the plaintext itself.
    context "when a value was stored before the column was encrypted" do
      it "encrypts it under SHA-256" do
        trn_request = create(:trn_request)
        write_raw(trn_request, :email, "legacy@example.com")
        write_raw(trn_request, :first_name, "Kevin")

        re_encryptor.call

        aggregate_failures do
          expect(readable_under_sha256?(trn_request, :email)).to be true
          expect(readable_under_sha256?(trn_request, :first_name)).to be true
          expect(trn_request.reload.email).to eq "legacy@example.com"
          expect(trn_request.first_name).to eq "Kevin"
        end
      end
    end

    context "when an encrypted column is NULL" do
      it "leaves it NULL rather than encrypting a nil" do
        trn_request = create(:trn_request, ni_number: nil)

        re_encryptor.call

        expect(
          trn_request.reload.read_attribute_before_type_cast(:ni_number),
        ).to be_nil
      end
    end

    context "with a resume cursor" do
      it "skips rows before the cursor and converts the rest" do
        first, second = create_list(:trn_request, 2)
        [first, second].each do |trn_request|
          write_under_sha1(trn_request, :email, trn_request.email)
        end

        described_class.new(
          resume_model: "TrnRequest",
          resume_id: second.id,
          logger: Logger.new(File::NULL),
        ).call

        aggregate_failures do
          expect(readable_under_sha256?(first, :email)).to be false
          expect(readable_under_sha256?(second, :email)).to be true
        end
      end

      it "skips models before the one the cursor names" do
        command = create(:console1984_command)
        trn_request = create(:trn_request)
        write_under_sha1(command, :statements, command.statements)
        write_under_sha1(trn_request, :email, trn_request.email)

        described_class.new(
          resume_model: "TrnRequest",
          resume_id: trn_request.id,
          logger: Logger.new(File::NULL),
        ).call

        aggregate_failures do
          expect(readable_under_sha256?(command, :statements)).to be false
          expect(readable_under_sha256?(trn_request, :email)).to be true
        end
      end

      # The gems' models are namespaced, and the cursor arrives as a rake
      # argument string.
      it "accepts a namespaced model" do
        command = create(:console1984_command)
        write_under_sha1(command, :statements, command.statements)

        described_class.new(
          resume_model: "Console1984::Command",
          resume_id: command.id.to_s,
          logger: Logger.new(File::NULL),
        ).call

        expect(readable_under_sha256?(command, :statements)).to be true
      end

      it "raises naming the models when given an unknown one" do
        expect { described_class.new(resume_model: "Widget", resume_id: 1) }.to(
          raise_error(ArgumentError, /Widget is not one of/),
        )
      end

      it "raises when given an id without the model it belongs to" do
        expect { described_class.new(resume_id: 5) }.to raise_error(
          ArgumentError,
          /a resume id needs a resume model/,
        )
      end

      # A mistyped cursor should fail, not resume somewhere else
      it "raises on an id that isn't a plain decimal number" do
        aggregate_failures do
          %w[0x1F 1_0 0b11].each do |id|
            expect {
              described_class.new(resume_model: "TrnRequest", resume_id: id)
            }.to raise_error(ArgumentError), "expected #{id} to be refused"
          end
        end
      end
    end

    # The verifier pins this too. If the writer inherits a global true,
    # handle_deserialize_error returns the raw ciphertext instead of raising,
    # the SHA-1 fallback never runs, and that ciphertext gets encrypted again as
    # though it were plaintext.
    context "when support_unencrypted_data is enabled globally" do
      before do
        allow(ActiveRecord::Encryption.config).to receive(
          :support_unencrypted_data,
        ).and_return(true)
      end

      it "still reads a SHA-1 row through the SHA-1 reader" do
        trn_request = create(:trn_request)
        write_under_sha1(trn_request, :email, "legacy@example.com")

        re_encryptor.call

        expect(trn_request.reload.email).to eq "legacy@example.com"
      end

      # The model's own type would hand this back as plaintext and the run
      # would encrypt it again, which verification would then read as fine.
      # Without the pin the double-encryption check would also stop it, so the
      # spec checks the error is the unreadable one, not that.
      it "stops on a non-deterministic value readable under neither digest rather than encrypting it again" do
        trn_request = create(:trn_request)
        write_under_unknown_key(trn_request, :first_name, "Kevin")
        ciphertext = trn_request.read_attribute_before_type_cast(:first_name)

        aggregate_failures do
          expect { re_encryptor.call }.to raise_error(
            ActiveRecord::Encryption::Errors::Decryption,
            /TrnRequest##{trn_request.id}/,
          ) { |error| expect(error).not_to be_a(Pii::ReEncryptor::EncryptedTwice) }
          expect(
            trn_request.reload.read_attribute_before_type_cast(:first_name),
          ).to eq ciphertext
        end
      end

      # Console commands skip the double-encryption check, so the pin is all
      # that stops their unreadable ciphertext being encrypted again.
      it "stops on a console command readable under neither digest" do
        command = create(:console1984_command)
        write_under_unknown_key(command, :statements, "TrnRequest.count")
        ciphertext = command.read_attribute_before_type_cast(:statements)

        aggregate_failures do
          expect { re_encryptor.call }.to raise_error(
            ActiveRecord::Encryption::Errors::Decryption,
            /Console1984::Command##{command.id}/,
          )
          expect(command.reload.read_attribute_before_type_cast(:statements)).to(
            eq(ciphertext),
          )
        end
      end
    end

    # A missing key isn't a property of any row, so no skip cursor would help.
    context "when the encryption configuration is broken" do
      it "raises rather than naming a row" do
        write_under_sha1(create(:trn_request), :email, "legacy@example.com")
        allow(ActiveRecord::Encryption.config).to receive(
          :deterministic_key,
        ).and_raise(
          ActiveRecord::Encryption::Errors::Configuration,
          "Missing Active Record encryption credential",
        )

        expect { re_encryptor.call }.to raise_error(
          ActiveRecord::Encryption::Errors::Configuration,
          /\AMissing Active Record encryption credential/,
        )
      end
    end

    # Writing it back would keep it encrypted twice under the new digest, and
    # verification would go on counting it however often the conversion ran.
    context "when a value was encrypted twice" do
      it "raises naming the row and a cursor that skips it, leaving it as it was" do
        trn_request = create(:trn_request)
        inner = TrnRequest.type_for_attribute(:first_name).serialize("Kevin")
        write_under_sha1(trn_request, :first_name, inner)
        ciphertext = trn_request.read_attribute_before_type_cast(:first_name)
        id = trn_request.id

        aggregate_failures do
          expect { re_encryptor.call }.to raise_error(
            Pii::ReEncryptor::EncryptedTwice,
            /TrnRequest##{id}: first_name decrypts to more ciphertext.*\[TrnRequest,#{id + 1}\]/,
          )
          expect(
            trn_request.reload.read_attribute_before_type_cast(:first_name),
          ).to eq ciphertext
        end
      end
    end

    # People type console commands, and one can quote ciphertext copied from a
    # column, which is text rather than a second layer of encryption.
    context "when a console command quotes ciphertext" do
      it "converts it as the text it is" do
        quoted = TrnRequest.type_for_attribute(:first_name).serialize("Kevin")
        command = create(:console1984_command)
        write_under_sha1(command, :statements, quoted)

        re_encryptor.call

        aggregate_failures do
          expect(readable_under_sha256?(command, :statements)).to be true
          expect(command.reload.statements).to eq quoted
        end
      end
    end

    context "when a value is readable under neither digest" do
      it "raises naming the row and a cursor that skips only that row" do
        trn_request = create(:trn_request)
        write_under_unknown_key(trn_request, :email, trn_request.email)

        expect { re_encryptor.call }.to raise_error(
          ActiveRecord::Encryption::Errors::Base,
          /TrnRequest##{trn_request.id}.*pii:re_encrypt\[TrnRequest,#{trn_request.id + 1}\]/,
        )
      end

      # Rolling back the batch would leave every row between the last logged
      # cursor and this one on SHA-1, and skipping past it would lose them.
      it "keeps the rows before it in the batch and leaves the ones after it" do
        before_it, bad, after_it = create_list(:trn_request, 3)
        [before_it, after_it].each do |trn_request|
          write_under_sha1(trn_request, :email, trn_request.email)
        end
        write_under_unknown_key(bad, :email, bad.email)

        expect { re_encryptor.call }.to raise_error(
          ActiveRecord::Encryption::Errors::Base,
        )

        aggregate_failures do
          expect(readable_under_sha256?(before_it, :email)).to be true
          expect(readable_under_sha256?(after_it, :email)).to be false
        end
      end
    end
  end
end
