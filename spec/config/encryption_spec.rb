# frozen_string_literal: true
require "rails_helper"

# Key derivation moved from SHA-1 to SHA-256, and specs that encrypt and
# decrypt in one process pass under either digest. A silent revert of the
# configuration wouldn't surface until rows stopped decrypting in production,
# so these assert the intended state directly.
RSpec.describe "Active Record encryption configuration" do
  let(:config) { ActiveRecord::Encryption.config }

  it "derives keys with SHA-256" do
    expect(config.hash_digest_class).to eq OpenSSL::Digest::SHA256
  end

  # support_sha1_for_non_deterministic_encryption is a writer with no reader: it
  # appends a previous scheme. Assert what it buys instead of whether it was
  # set.
  it "still reads non-deterministic columns written before the change" do
    trn_request = create(:trn_request, first_name: "Kevin")
    write_under_sha1(trn_request, :first_name, "Kevin")

    expect(trn_request.reload.first_name).to eq "Kevin"
  end

  it "gives every non-deterministic column a SHA-1 fallback" do
    aggregate_failures do
      non_deterministic_attributes.each do |name, attribute|
        expect(name.constantize.type_for_attribute(attribute).previous_types).not_to(
          be_empty,
          "expected #{name}##{attribute} to have a SHA-1 fallback",
        )
      end
    end
  end

  it "gives the deterministic email no SHA-1 fallback of its own" do
    expect(TrnRequest.type_for_attribute(:email).previous_types).to be_empty
  end

  # These are named rather than derived, so the specs have to be what keeps
  # them honest. An attribute added to a model, or its determinism changed,
  # would otherwise be silently left on the old digest.
  describe "the named attribute lists" do
    let(:declared) do
      Pii::ENCRYPTED_ATTRIBUTES.keys.index_with do |name|
        name.constantize.encrypted_attributes.to_a
      end
    end

    it "covers every encrypted attribute the models declare" do
      expect(Pii::ENCRYPTED_ATTRIBUTES.transform_values(&:sort)).to eq(
        declared.transform_values(&:sort),
      )
    end

    # The lists name models as well as attributes, so a newly encrypted model
    # would otherwise be missed entirely rather than caught by the spec above.
    # The gems' models inherit from ActiveRecord::Base, not ApplicationRecord,
    # so the search starts there.
    it "covers every model that declares an encrypted attribute" do
      Rails.application.eager_load!

      expect(Pii::MODEL_NAMES).to match_array(encrypted_models.map(&:name))
    end

    it "marks exactly the attributes the models treat as deterministic" do
      deterministic = declared.to_h { |name, attributes| [name, deterministic_of(name, attributes)] }

      expect(Pii::DETERMINISTIC_ATTRIBUTES.transform_values(&:sort)).to eq(
        deterministic
          .reject { |_, attributes| attributes.empty? }
          .transform_values(&:sort),
      )
    end
  end

  def encrypted_models
    ActiveRecord::Base.descendants.select do |model|
      !model.abstract_class? && model.base_class == model &&
        model.encrypted_attributes.present?
    end
  end

  def deterministic_of(name, attributes)
    model = name.constantize
    attributes.select { |attribute| model.type_for_attribute(attribute).deterministic? }
  end

  def non_deterministic_attributes
    Pii::ENCRYPTED_ATTRIBUTES.flat_map do |name, attributes|
      deterministic = Pii::DETERMINISTIC_ATTRIBUTES.fetch(name, [])
      (attributes - deterministic).map { |attribute| [name, attribute] }
    end
  end
end
