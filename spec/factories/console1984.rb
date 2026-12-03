# frozen_string_literal: true

# The console1984 and audits1984 gems record console sessions and their audits.
# Their commands and audit notes are encrypted, so the encryption specs need
# rows of each.
FactoryBot.define do
  factory :console1984_user, class: "Console1984::User" do
    sequence(:username) { |n| "developer#{n}" }
  end

  factory :console1984_session, class: "Console1984::Session" do
    association :user, factory: :console1984_user
    reason { "Investigating a support ticket" }
  end

  factory :console1984_command, class: "Console1984::Command" do
    association :session, factory: :console1984_session
    statements { "TrnRequest.count" }
  end

  factory :audits1984_audit, class: "Audits1984::Audit" do
    association :session, factory: :console1984_session
    auditor { association(:staff, email: Faker::Internet.unique.email) }
    notes { "Checked the session" }
  end
end
