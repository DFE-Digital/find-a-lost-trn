require "rails_helper"

# Covers signing in to the support interface with a password, which staff
# use when the identity_auth_service feature is off, and the emails Devise
# sends along the way.
RSpec.describe "Staff authentication", type: :system do
  before { FeatureFlag.activate(:service_open) }

  it "signs in and out with a password" do
    given_i_am_a_confirmed_staff_member
    when_i_visit_the_support_interface
    then_i_see_the_sign_in_page_with(
      "You need to sign in or sign up before continuing.",
    )

    when_i_sign_in_with("example")
    then_i_see_the_support_interface_with("Signed in successfully.")

    when_i_sign_out
    then_i_see_the_sign_in_page_with("Signed out successfully.")

    when_i_visit_the_support_interface
    then_i_see_the_sign_in_page_with(
      "You need to sign in or sign up before continuing.",
    )
  end

  it "rejects a wrong password" do
    given_i_am_a_confirmed_staff_member
    when_i_sign_in_with("wrong-password")
    then_i_see_the_sign_in_page_with("Invalid email or password.")
  end

  it "locks the account after too many failed attempts until unlocked from the email" do
    given_i_am_a_confirmed_staff_member_with_one_attempt_left
    when_i_sign_in_with("wrong-password")
    then_i_see_the_sign_in_page_with("Your account is locked.")

    when_i_sign_in_with("example")
    then_i_see_the_sign_in_page_with("Your account is locked.")

    when_i_follow_the_link_in_the_email("Unlock instructions")
    then_i_see_the_sign_in_page_with(
      "Your account has been unlocked successfully. Please sign in to continue.",
    )

    when_i_sign_in_with("example")
    then_i_see_the_start_page_with("Signed in successfully.")
  end

  it "resets a forgotten password from the email" do
    given_i_am_a_confirmed_staff_member
    when_i_ask_to_reset_my_password
    then_i_see_the_sign_in_page_with(
      "You will receive an email with instructions on how to reset your password in a few minutes.",
    )

    when_i_follow_the_link_in_the_email("Reset password instructions")
    and_i_choose_the_new_password("a-new-password")
    then_i_see_the_start_page_with(
      "Your password has been changed successfully. You are now signed in.",
    )

    when_i_visit_the_support_interface
    then_i_see_the_support_interface

    when_i_sign_out
    and_i_sign_in_with("example")
    then_i_see_the_sign_in_page_with("Invalid email or password.")

    when_i_sign_in_with("a-new-password")
    then_i_see_the_start_page_with("Signed in successfully.")
  end

  it "asks an unconfirmed staff member to confirm their email from the email" do
    given_i_am_an_unconfirmed_staff_member
    when_i_sign_in_with("example")
    then_i_see_the_sign_in_page_with(
      "You have to confirm your email address before continuing.",
    )

    when_i_ask_for_the_confirmation_instructions_again
    then_i_see_the_sign_in_page_with(
      "You will receive an email with instructions for how to confirm your email address in a few minutes.",
    )

    when_i_follow_the_link_in_the_email("Confirmation instructions")
    then_i_see_the_sign_in_page_with(
      "Your email address has been successfully confirmed.",
    )

    when_i_sign_in_with("example")
    then_i_see_the_start_page_with("Signed in successfully.")
  end

  it "signs out a session left idle for 30 minutes" do
    given_i_am_a_confirmed_staff_member
    when_i_sign_in_with("example")
    then_i_see_the_start_page_with("Signed in successfully.")

    when_i_leave_the_session_idle_for(31.minutes)
    and_i_visit_the_support_interface
    then_i_see_the_sign_in_page_with(
      "Your session expired. Please sign in again to continue.",
    )
  end

  it "keeps a staff member who asked to be remembered signed in after the session cookie goes" do
    given_i_am_a_confirmed_staff_member
    when_i_sign_in_with("example", remember_me: true)
    then_i_see_the_start_page_with("Signed in successfully.")

    when_the_session_cookie_is_removed
    and_i_visit_the_support_interface
    then_i_see_the_support_interface
  end

  it "signs out a staff member who didn't ask to be remembered when the session cookie goes" do
    given_i_am_a_confirmed_staff_member
    when_i_sign_in_with("example")
    then_i_see_the_start_page_with("Signed in successfully.")

    when_the_session_cookie_is_removed
    and_i_visit_the_support_interface
    then_i_see_the_sign_in_page_with(
      "You need to sign in or sign up before continuing.",
    )
  end

  private

  def given_i_am_a_confirmed_staff_member
    create(:staff, confirmed_at: Time.current)
  end

  def given_i_am_a_confirmed_staff_member_with_one_attempt_left
    create(
      :staff,
      confirmed_at: Time.current,
      failed_attempts: Devise.maximum_attempts - 1,
    )
  end

  def given_i_am_an_unconfirmed_staff_member
    create(:staff)
  end

  def when_i_visit_the_support_interface
    visit support_interface_trn_requests_path
  end
  alias_method :and_i_visit_the_support_interface,
               :when_i_visit_the_support_interface

  def when_i_sign_in_with(password, remember_me: false)
    visit new_staff_session_path
    fill_in "Email", with: "test@example.org"
    fill_in "Password", with: password
    check "Remember me?", allow_label_click: true if remember_me
    click_button "Sign in"
  end
  alias_method :and_i_sign_in_with, :when_i_sign_in_with

  def when_i_sign_out
    visit "/staff/sign_out"
  end

  def when_i_ask_to_reset_my_password
    visit new_staff_session_path
    click_link "Forgot your password?"
    fill_in "Email", with: "test@example.org"
    click_button "Send me reset password instructions"
  end

  def and_i_choose_the_new_password(password)
    fill_in "Password", with: password
    fill_in "Password confirmation", with: password
    click_button "Change my password"
  end

  def when_i_ask_for_the_confirmation_instructions_again
    click_link "Didn't receive confirmation instructions?"
    fill_in "Email", with: "test@example.org"
    click_button "Resend confirmation instructions"
  end

  def when_i_follow_the_link_in_the_email(subject)
    perform_enqueued_jobs
    message =
      ActionMailer::Base.deliveries.reverse.find do |delivery|
        delivery.subject == subject && delivery.to == ["test@example.org"]
      end
    raise "No #{subject.inspect} email to test@example.org" unless message

    link = URI.parse(message.body.to_s[%r{http://localhost:3000/staff/\S+}])
    visit "#{link.path}?#{link.query}"
  end

  def when_i_leave_the_session_idle_for(duration)
    travel duration
  end

  def when_the_session_cookie_is_removed
    page.driver.remove_cookie(
      Rails.application.config.session_options.fetch(:key),
    )
  end

  def then_i_see_the_sign_in_page_with(message)
    aggregate_failures do
      expect(page).to have_current_path(new_staff_session_path)
      expect(page).to have_content(message)
    end
  end

  def then_i_see_the_support_interface
    aggregate_failures do
      expect(page).to have_current_path(support_interface_trn_requests_path)
      expect(page).to have_title("TRN Requests")
    end
  end

  def then_i_see_the_support_interface_with(message)
    aggregate_failures do
      then_i_see_the_support_interface
      expect(page).to have_content(message)
    end
  end

  # Signing in from the sign-in page itself has no page to return to, so
  # Devise sends staff to the root path, which redirects to the start page
  def then_i_see_the_start_page_with(message)
    aggregate_failures do
      expect(page).to have_current_path(start_path)
      expect(page).to have_content(message)
    end
  end
end
