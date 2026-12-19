source "https://rubygems.org"

# Bundle edge Rails instead: gem "rails", github: "rails/rails", branch: "main"
gem "rails", "~> 8.1.4"
# The modern asset pipeline for Rails [https://github.com/rails/propshaft]
gem "propshaft"
# Use postgresql as the database for Active Record
gem "pg", "~> 1.7"
# json 3.x rejects the positional options hash ActiveSupport::JSON.decode still passes.
gem "json", "~> 2.13"
# Use the Puma web server [https://github.com/puma/puma]
gem "puma", ">= 5.0"
# Use JavaScript with ESM import maps [https://github.com/rails/importmap-rails]
gem "importmap-rails"
# Hotwire's SPA-like page accelerator [https://turbo.hotwired.dev]
gem "turbo-rails"
# Hotwire's modest JavaScript framework [https://stimulus.hotwired.dev]
gem "stimulus-rails"
# Use Tailwind CSS [https://github.com/rails/tailwindcss-rails]
gem "tailwindcss-rails"
# Build JSON APIs with ease [https://github.com/rails/jbuilder]
gem "jbuilder"

# Google operator login (openid email only). Account is not the Drive writer.
gem "omniauth-google-oauth2"
gem "omniauth-rails_csrf_protection"

# Bank-statement XLSX (CSV uses the csv gem). Summary spreadsheet reuses rubyXL.
gem "rubyXL"
gem "csv"

# Package-archive writer (dedicated Drive account). Operator login stays openid email.
gem "google-apis-drive_v3"
gem "googleauth"

# In-process DANFE photo decode (QR / CODE-128). No cloud vision vendor.
gem "chunky_png"
gem "pure_jpeg"
gem "qrio"

# Use Active Model has_secure_password [https://guides.rubyonrails.org/active_model_basics.html#securepassword]
# gem "bcrypt", "~> 3.1.7"

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[ windows jruby ]

# Use the database-backed adapters for Rails.cache, Active Job, and Action Cable
gem "solid_cache"
gem "solid_queue"
gem "solid_cable"

# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", require: false

# Add HTTP asset caching/compression and X-Sendfile acceleration to Puma [https://github.com/basecamp/thruster/]
gem "thruster", require: false

group :development, :test do
  # See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem
  gem "debug", platforms: %i[ mri windows ], require: "debug/prelude"

  # Audits gems for known security defects (use config/bundler-audit.yml to ignore issues)
  gem "bundler-audit", require: false

  # Static analysis for security vulnerabilities [https://brakemanscanner.org/]
  gem "brakeman", require: false

  # Omakase Ruby styling [https://github.com/rails/rubocop-rails-omakase/]
  gem "rubocop-rails-omakase", require: false

  # Lint and autocorrect ERB templates (rubocop only covers .rb files)
  gem "erb_lint", require: false

  gem "rspec-rails"

  # Fixture PNGs for Real CODE-128 / QR proofs (C12, C13).
  gem "barby"
  gem "rqrcode"
end

group :test do
  # Screen proofs: Capybara drives Chrome over CDP (no chromedriver download).
  gem "capybara"
  gem "cuprite"
end

group :development do
  # Use console on exceptions pages [https://github.com/rails/web-console]
  gem "web-console"

  # Pre-commit (CI-04): RuboCop + erb_lint on staged files. Install hooks with bin/lefthook install.
  gem "lefthook", require: false

  # SSH deploy to the always-on VM (ADR-0017). Not loaded in the production image.
  gem "kamal", require: false
end
