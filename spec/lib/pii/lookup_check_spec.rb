# frozen_string_literal: true
require "rails_helper"

RSpec.describe Pii::LookupCheck do
  subject(:lookup_check) { described_class.new(logger: Logger.new(log)) }

  let(:log) { StringIO.new }

  describe "#call" do
    context "when every row reads under the current digest" do
      it "passes, and says so for each model" do
        create(:trn_request, email: "kevin@example.com")
        create(:console1984_command)
        create(:audits1984_audit)

        aggregate_failures do
          expect(lookup_check.call).to be true
          expect(log.string).to include(
            "pii:check_lookups TrnRequest: reads=true finds_by_email=true",
          )
          expect(log.string).to include(
            "pii:check_lookups Console1984::Command: reads=true",
          )
        end
      end
    end

    # This is what the check shows before a conversion, and what users would
    # meet if they reached the app before their rows were converted.
    context "when a TRN request's email still holds SHA-1 ciphertext" do
      it "fails without trying the lookup" do
        trn_request = create(:trn_request)
        write_under_sha1(trn_request, :email, trn_request.email)

        aggregate_failures do
          expect(lookup_check.call).to be false
          expect(log.string).to include(
            "pii:check_lookups TrnRequest: reads=false finds_by_email=false",
          )
        end
      end
    end

    context "when a table has no rows" do
      it "passes and says there was nothing to check" do
        aggregate_failures do
          expect(lookup_check.call).to be true
          expect(log.string).to include(
            "pii:check_lookups Audits1984::Audit: no rows to check",
          )
        end
      end
    end

    # It runs in deployed environments, where its output reaches the logs.
    it "never logs the values it reads" do
      create(:trn_request, email: "kevin@example.com", first_name: "Kevin")

      lookup_check.call

      aggregate_failures do
        expect(log.string).not_to include "kevin@example.com"
        expect(log.string).not_to include "Kevin"
      end
    end
  end
end
