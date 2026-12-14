# frozen_string_literal: true

source "https://rubygems.org"
git_source(:github) { |repo| "https://github.com/#{repo}.git" }

ruby "3.4.12"

# Nothing in the app calls Addressable, but google-apis-core and signet do
# in production. 2.10 fixes URI and template advisories open against 2.9.
gem "addressable", "~> 2.10"
gem "audits1984", "~> 0.1.7"
gem "bootsnap", require: false
gem "console1984", "~> 0.2.2"
gem "cssbundling-rails"
gem "csv"
gem "data_migrate"
gem "devise"
# 3.0 moves invitations out of the staff table into one of its own, which
# needs a data migration
gem "devise_invitable", "~> 2.0.14"
gem "dfe-analytics",
    github: "DFE-Digital/dfe-analytics",
    ref: "1beb572140130981efc7c7a77229c1702c7e79bd" # v1.16.1
gem "dfe-autocomplete",
    require: "dfe/autocomplete",
    github: "DFE-Digital/dfe-autocomplete",
    ref: "11738c0"
gem "faraday", "~> 2.9"
gem "gds_zendesk"
gem "govuk-components", "~> 6.4"
gem "govuk_design_system_formbuilder"
gem "govuk_markdown", "~> 2.0"
gem "jsbundling-rails"
gem "logstop", "~> 0.4.1"
gem "mail-notify"
# representable (via dfe-analytics' BigQuery client) requires multi_json without
# declaring it, and googleauth no longer pulls it in
gem "multi_json"
gem "mutex_m"
gem "okcomputer", "~> 1.18"
gem "omniauth-oauth2", "~> 1.8"
gem "omniauth-rails_csrf_protection"
gem "ostruct"
gem "pg", "~> 1.5"
gem "puma", "~> 8.1"
gem "rack-attack"
gem "rails", "~> 8.1.3"
gem "sentry-rails"
gem "sidekiq", "< 7" # v7 requires Redis 6.2 that Azure doesn't support yet
gem "sidekiq-cron", "~> 2.4"
gem "sprockets-rails"
gem "tzinfo-data", platforms: %i[mingw mswin x64_mingw jruby]

# Use Redis adapter to run Action Cable in production
# gem "redis", "~> 4.0"

# Use Kredis to get higher-level data types in Redis [https://github.com/rails/kredis]
# gem "kredis"

# Use Active Model has_secure_password [https://guides.rubyonrails.org/active_model_basics.html#securepassword]
# gem "bcrypt", "~> 3.1.7"

# Use Sass to process CSS
# gem "sassc-rails"

# Use Active Storage variants [https://guides.rubyonrails.org/active_storage_overview.html#transforming-images]
# gem "image_processing", "~> 1.2"

group :development, :test do
  gem "debug", platforms: %i[mri mingw x64_mingw]
  gem "dotenv-rails"
  gem "factory_bot_rails"
  gem "pry-byebug"
end

group :development do
  gem "foreman", "~> 0.87.2"
  gem "rladr", "~> 1.2"
  gem "web-console"

  # Add speed badges [https://github.com/MiniProfiler/rack-mini-profiler]
  # gem "rack-mini-profiler"

  # Speed up commands on slow machines / big apps [https://github.com/rails/spring]
  gem "spring"
  gem "spring-commands-rspec"

  gem "prettier_print", "~> 1.2.1", require: false
  gem "rubocop-govuk", require: false
  gem "solargraph", require: false
  gem "solargraph-rails", require: false
  gem "syntax_tree", "~> 6.3", require: false
  gem "syntax_tree-haml", "~> 4.0", require: false
  gem "syntax_tree-rbs", "~> 1.0.0", require: false

  gem "rails-erd"
end

group :test do
  gem "capybara", "~> 3.40"
  gem "capybara-email"
  gem "cuprite", "~> 0.15"
  gem "faker"
  gem "rspec"
  gem "rspec-rails"
  gem "shoulda-matchers", "~> 6.5"
  gem "vcr", "~> 6.3"
  gem "webmock", "~> 3.25"
end

# Not development, where Rails' own logger keeps Logstop.guard and
# verbose_query_logs working. Test needs it to spec the log redaction.
group :production, :test do
  gem "rails_semantic_logger", ">= 4.20", "< 5"
end
