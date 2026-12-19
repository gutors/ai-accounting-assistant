require "rails_helper"

RSpec.describe "Production deploy config" do
  def read(path)
    Rails.root.join(path).read
  end

  it "production Active Storage uses local Disk" do
    production = read("config/environments/production.rb")

    expect(production).to include("config.active_storage.service = :local")
    expect(read("config/storage.yml")).to match(/^local:/)
  end

  it "production databases take host from DB_HOST" do
    production = read("config/database.yml").split(/^production:/, 2).last

    %w[primary cache queue cable].each do |role|
      block = production[/^  #{role}:.*?(?=^  [a-z]|\z)/m]
      expect(block).to include('host: <%= ENV["DB_HOST"] %>')
    end
  end

  it "production databases keep the four production names" do
    production = read("config/database.yml").split(/^production:/, 2).last

    expect(production).to include("ai_accounting_assistant_production")
    expect(production).to include("ai_accounting_assistant_production_cache")
    expect(production).to include("ai_accounting_assistant_production_queue")
    expect(production).to include("ai_accounting_assistant_production_cable")
  end

  it "production image sets SOLID_QUEUE_IN_PUMA" do
    expect(read("Dockerfile")).to include('SOLID_QUEUE_IN_PUMA="1"')
  end

  it "production excludes /up from the SSL redirect" do
    production = read("config/environments/production.rb")

    expect(production).to include('request.path == "/up"')
    expect(production).to match(/config\.ssl_options\s*=\s*\{\s*redirect:\s*\{\s*exclude:/)
  end

  it "production hosts allow app.gutors.com.br and exclude /up" do
    production = read("config/environments/production.rb")

    expect(production).to include("app.gutors.com.br")
    expect(production).to include("config.hosts")
    expect(production).to match(/config\.host_authorization\s*=\s*\{\s*exclude:.*request\.path == "\/up"/)
  end

  it "Kamal proxy host is app.gutors.com.br" do
    expect(read("config/deploy.yml")).to match(/host:\s*app\.gutors\.com\.br/)
  end

  it "Kamal proxy response timeout is at least 300" do
    timeout = read("config/deploy.yml")[/response_timeout:\s*(\d+)/, 1]

    expect(timeout.to_i).to be >= 300
  end

  it "Kamal mounts a volume at /rails/storage" do
    expect(read("config/deploy.yml")).to match(/volumes:\n(?:  - .+\n)*  - "[^"]+:\/rails\/storage"/)
  end

  it "Kamal accessory uses postgres 16" do
    expect(read("config/deploy.yml")).to include("postgres:16")
  end

  it "Kamal registry server is ghcr.io" do
    expect(read("config/deploy.yml")).to match(/server:\s*ghcr\.io/)
  end

  it "Gemfile declares kamal" do
    expect(read("Gemfile")).to match(/^\s*gem ["']kamal["']/)
  end

  it "Kamal files contain no live secret values" do
    files = [ read("config/deploy.yml"), read(".kamal/secrets") ].join("\n")

    expect(files).not_to match(/RAILS_MASTER_KEY=\h{32}/)
    expect(files).not_to match(/BEGIN (RSA |OPENSSH )?PRIVATE KEY/)
    expect(read(".kamal/secrets")).to include("$RAILS_MASTER_KEY")
  end

  it "deploy workflow runs after CI succeeds on main" do
    workflow = read(".github/workflows/deploy.yml")

    expect(workflow).to include("workflow_run")
    expect(workflow).to include("CI")
    expect(workflow).to include("main")
    expect(workflow).to include("success")
  end

  it "deploy workflow fails unless public /up is 200" do
    workflow = read(".github/workflows/deploy.yml")

    expect(workflow).to include("https://app.gutors.com.br/up")
    expect(workflow).to include('test "$code" = "200"')
  end

  it "deploy workflow contains no live secret values" do
    workflow = read(".github/workflows/deploy.yml")

    expect(workflow).not_to match(/BEGIN (RSA |OPENSSH )?PRIVATE KEY/)
    expect(workflow).to include("secrets.")
  end

  it "deploy runbook names app.gutors.com.br" do
    expect(read("docs/deploy.md")).to include("app.gutors.com.br")
  end

  it "deploy runbook inventories ports with ss and docker ps" do
    runbook = read("docs/deploy.md")

    expect(runbook).to include("ss -tlnp")
    expect(runbook).to include("docker ps")
  end

  it "deploy runbook names the Google OAuth callback" do
    runbook = read("docs/deploy.md")

    expect(runbook).to include("/auth/google_oauth2/callback")
    expect(runbook).to include("app.gutors.com.br")
  end

  it "deploy runbook names Postgres dump and storage volume backup" do
    runbook = read("docs/deploy.md")

    expect(runbook).to match(/pg_dump|Postgres dump/)
    expect(runbook).to include("/rails/storage")
  end

  it "deploy runbook names the VPS cutover steps" do
    runbook = read("docs/deploy.md")

    expect(runbook).to match(/restore/)
    expect(runbook).to include("volume")
    expect(runbook).to include("DNS")
    expect(runbook).to include("servers")
  end
end
