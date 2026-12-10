require "rails_helper"

RSpec.describe "Staff session timeout", type: :request do
  include Devise::Test::IntegrationHelpers

  let(:staff) { create(:staff, confirmed_at: Time.current) }

  before do
    FeatureFlag.activate(:service_open)
    sign_in staff
    get support_interface_trn_requests_path
    travel 31.minutes
  end

  context "when a form is submitted after the session expires" do
    context "with a Referer from this service" do
      it "returns to the page the form was on" do
        post "/support/trn-requests/exports",
             headers: {
               "Referer" => "http://www.example.com/support/zendesk",
             }

        aggregate_failures do
          expect(response).to redirect_to(
            "http://www.example.com/support/zendesk",
          )
          expect(flash[:alert]).to eq(
            "Your session expired. Please sign in again to continue.",
          )
        end
      end
    end

    context "with a Referer from another site" do
      it "stays on this service" do
        post "/support/trn-requests/exports",
             headers: {
               "Referer" => "https://phishing.example/sign-in?next=support",
             }

        expect(response).to redirect_to(
          "http://www.example.com/sign-in?next=support",
        )
      end
    end
  end
end
