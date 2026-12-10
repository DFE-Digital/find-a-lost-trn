# frozen_string_literal: true
require "rails_helper"
require "rake"

# The maintenance window gates its next steps on these tasks' exit statuses, so
# the aborts are load-bearing rather than a convenience.
RSpec.describe "pii rake tasks" do
  let(:task_names) { %w[pii:re_encrypt pii:verify pii:check_lookups] }

  before(:all) { Rails.application.load_tasks if Rake::Task.tasks.empty? }

  before do
    task_names.each { |name| Rake::Task[name].reenable }
    # The tasks log to stdout, which would otherwise fill the spec output
    allow(Pii).to receive(:task_logger).and_return(Logger.new(File::NULL))
  end

  # A task whose body runs twice would double the length of the window. Rails
  # appends a second action when tasks are loaded again, which happens if
  # anything the app eager loads calls load_tasks.
  it "gives each task one action, so its body runs once" do
    Rails.application.eager_load!

    expect(task_names.map { |name| Rake::Task[name].actions.size }).to all(eq 1)
  end

  describe "pii:verify" do
    context "when every value reads under the current digest" do
      it "completes without aborting" do
        create(:trn_request)

        expect { Rake::Task["pii:verify"].invoke }.not_to raise_error
      end
    end

    context "when a value still holds SHA-1 ciphertext" do
      it "aborts, so a caller checking the exit status stops" do
        trn_request = create(:trn_request)
        write_under_sha1(trn_request, :email, "legacy@example.com")

        expect { Rake::Task["pii:verify"].invoke }.to raise_error(SystemExit)
      end
    end
  end

  describe "pii:re_encrypt" do
    it "converts the rows it finds" do
      trn_request = create(:trn_request)
      write_under_sha1(trn_request, :email, trn_request.email)

      Rake::Task["pii:re_encrypt"].invoke

      expect(readable_under_sha256?(trn_request, :email)).to be true
    end

    it "passes the resume model through to the re-encryptor" do
      expect { Rake::Task["pii:re_encrypt"].invoke("Widget", "1") }.to raise_error(
        ArgumentError,
        /Widget is not one of/,
      )
    end

    # A task that dropped the cursor would convert both rows
    it "passes the resume id through, starting from that row" do
      before_cursor, at_cursor = create_list(:trn_request, 2)
      [before_cursor, at_cursor].each do |trn_request|
        write_under_sha1(trn_request, :email, trn_request.email)
      end

      Rake::Task["pii:re_encrypt"].invoke("TrnRequest", at_cursor.id.to_s)

      aggregate_failures do
        expect(readable_under_sha256?(before_cursor, :email)).to be false
        expect(readable_under_sha256?(at_cursor, :email)).to be true
      end
    end
  end

  describe "pii:check_lookups" do
    context "when a lookup fails" do
      it "aborts" do
        trn_request = create(:trn_request)
        write_under_sha1(trn_request, :email, trn_request.email)

        expect { Rake::Task["pii:check_lookups"].invoke }.to raise_error(
          SystemExit,
        )
      end
    end
  end
end
