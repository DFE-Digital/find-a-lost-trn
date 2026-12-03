# frozen_string_literal: true
require "rails_helper"

# Key derivation moved from SHA-1 to SHA-256, and specs that encrypt and
# decrypt in one process pass under either digest. A silent revert of the
# configuration, or the SHA-1 fallback coming back, wouldn't surface until rows
# were written that the next change couldn't read, so these assert the intended
# state directly.
RSpec.describe "Active Record encryption configuration" do
  it "derives keys with SHA-256" do
    expect(ActiveRecord::Encryption.config.hash_digest_class).to eq(
      OpenSSL::Digest::SHA256,
    )
  end

  # The gems' models inherit from ActiveRecord::Base, not ApplicationRecord, so
  # the search starts there.
  it "gives no encrypted attribute a previous scheme" do
    Rails.application.eager_load!

    aggregate_failures do
      expect(encrypted_models).not_to be_empty
      encrypted_models.each do |model|
        model.encrypted_attributes.each do |attribute|
          expect(model.type_for_attribute(attribute).previous_types).to(
            be_empty,
            "expected #{model.name}##{attribute} to have no previous scheme",
          )
        end
      end
    end
  end

  it "no longer reads a non-deterministic value written under SHA-1" do
    trn_request = create(:trn_request, first_name: "Kevin")
    write_under_sha1(trn_request, :first_name, "Kevin")

    expect { trn_request.reload.first_name }.to raise_error(
      ActiveRecord::Encryption::Errors::Decryption,
    )
  end

  it "no longer finds a TRN request whose email was written under SHA-1" do
    trn_request = create(:trn_request, email: "kevin@example.com")
    write_under_sha1(trn_request, :email, "kevin@example.com")

    expect(TrnRequest.where(email: "kevin@example.com")).to be_empty
  end

  def encrypted_models
    ActiveRecord::Base.descendants.select do |model|
      !model.abstract_class? && model.encrypted_attributes.present?
    end
  end
end
