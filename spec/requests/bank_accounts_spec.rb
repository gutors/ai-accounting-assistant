require "rails_helper"

RSpec.describe "Bank accounts", type: :request do
  it "POST /bank_accounts names the created account in the toast" do
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)

    post "/bank_accounts", params: { name: "Conta Principal", compe: "001", coordinates: "ag 1234" }

    expect(response).to have_http_status(:found)
    expect(response).to redirect_to("/setup?item=banks")
    bank_account = organization.bank_accounts.last
    expect(organization.bank_accounts.count).to eq(1)
    expect(bank_account).to be_active
    expect(bank_account.bank.presentation_name).to eq("Banco do Brasil")

    get "/setup?item=banks"
    row_html = row(response.body, "bank-account", bank_account_id: bank_account.id).to_html
    expect(row_html.index("Banco do Brasil")).to be < row_html.index("Conta Principal")
    expect(row_html.index("Conta Principal")).to be < row_html.index("ag 1234")
    expect(row_html.index("ag 1234")).to be < row_html.index("extrato-conta-principal")
    expect(toast_node(response.body)["data-toast-kind"]).to eq("success")
    expect(toast_message(response.body)).to eq("Conta bancária criada: Conta Principal.")
  end

  it "PATCH section form names the saved account in the toast" do
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)
    bank_account = BankAccount.create_for(
      organization: organization, name: "Conta Principal", compe: "001", coordinates: "ag 1234"
    )

    patch "/bank_accounts/#{bank_account.id}", params: { name: "Nova Conta", compe: "001", coordinates: "ag 1234" }

    expect(response).to have_http_status(:found)
    expect(response).to redirect_to("/setup?item=banks")
    bank_account.reload
    expect(bank_account.name).to eq("Nova Conta")
    expect(bank_account.slug).to eq("nova-conta")

    get "/setup?item=banks"
    expect_bank_account_add_form(response.body)
    expect(toast_node(response.body)["data-toast-kind"]).to eq("success")
    expect(toast_message(response.body)).to eq("Conta bancária salva: Nova Conta.")
  end

  it "PATCH active false names the deactivated account in the toast" do
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)
    bank_account = BankAccount.create_for(organization: organization, name: "Conta Principal", compe: "001")

    patch "/bank_accounts/#{bank_account.id}", params: { active: false }

    expect(response).to have_http_status(:found)
    expect(response).to redirect_to("/setup?item=banks")
    expect(BankAccount.find(bank_account.id)).not_to be_active

    get "/setup?item=banks"
    listed = row(response.body, "bank-account", bank_account_id: bank_account.id)
    expect(listed).to be_present
    expect(listed.to_html).to include("Conta Principal")
    expect(listed.to_html).to include("Inativa")
    expect_bank_account_add_form(response.body)
    expect(toast_node(response.body)["data-toast-kind"]).to eq("success")
    expect(toast_message(response.body)).to eq("Conta bancária desativada: Conta Principal.")
  end

  it "POST blank name opens Adicionar conta details on 422" do
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)

    post "/bank_accounts", params: { name: "", compe: "001", coordinates: "ag 1234" }

    expect(response).to have_http_status(:unprocessable_content)
    expect(organization.bank_accounts.count).to eq(0)
    details = bank_account_add_details(response.body)
    expect(details.has_attribute?("open")).to eq(true)
  end

  it "POST valid bank account then GET setup keeps Adicionar conta details closed" do
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)

    post "/bank_accounts", params: { name: "Conta Principal", compe: "001", coordinates: "ag 1234" }

    expect(response).to have_http_status(:found)
    get "/setup?item=banks"
    expect(bank_account_add_details(response.body).has_attribute?("open")).to eq(false)
  end

  it "POST colliding slug returns 422 add form with submitted fields and no toast" do
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)
    BankAccount.create_for(organization: organization, name: "Café", compe: "001")

    post "/bank_accounts", params: { name: "Cafe", compe: "033", coordinates: "ag 9" }

    expect(organization.bank_accounts.count).to eq(1)
    expect(response).to have_http_status(:unprocessable_content)
    form = bank_account_section_form(response.body)
    expect(form["action"]).to eq("/bank_accounts")
    expect(form.at_css('input[type="submit"][value="Adicionar conta"]')).to be_present
    expect(form.at_css("#name")["value"]).to eq("Cafe")
    expect(selected_compe(form)).to eq("033")
    expect(form.at_css("#coordinates")["value"]).to eq("ag 9")
    expect(toast_node(response.body)).to be_nil
  end

  it "PATCH colliding slug returns 422 edit form with submitted fields and no toast" do
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)
    BankAccount.create_for(organization: organization, name: "Café", compe: "001")
    other = BankAccount.create_for(organization: organization, name: "Outra", compe: "033")

    patch "/bank_accounts/#{other.id}", params: { name: "Cafe", compe: "033", coordinates: "x" }

    expect(other.reload.name).to eq("Outra")
    expect(response).to have_http_status(:unprocessable_content)
    form = bank_account_section_form(response.body)
    expect(form["action"]).to eq("/bank_accounts/#{other.id}")
    expect(form.at_css('input[type="submit"][value="Salvar conta"]')).to be_present
    expect(form.at_css("#name")["value"]).to eq("Cafe")
    expect(selected_compe(form)).to eq("033")
    expect(form.at_css("#coordinates")["value"]).to eq("x")
    expect(toast_node(response.body)).to be_nil
  end

  it "POST /bank_accounts persists active Banco do Brasil account and redirects" do
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)

    post "/bank_accounts", params: { name: "Conta Principal", compe: "001" }

    expect(response).to have_http_status(:found)
    expect(response).to redirect_to("/setup?item=banks")
    bank_account = organization.bank_accounts.last
    expect(bank_account).to be_active
    expect(bank_account.bank.presentation_name).to eq("Banco do Brasil")
    expect(bank_account.slug).to eq(ActiveSupport::Inflector.parameterize("Conta Principal"))

    get "/setup?item=banks"
    expect(response.body).to include("Conta Principal")
    expect(response.body).to include("extrato-#{bank_account.slug}")
  end

  it "POST /bank_accounts BB agencia 1234 shows extrato-bb-agencia-1234" do
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)

    post "/bank_accounts", params: { name: "BB agência 1234", compe: "001" }

    expect(organization.bank_accounts.last.slug).to eq("bb-agencia-1234")
    get "/setup?item=banks"
    expect(response.body).to include("extrato-bb-agencia-1234")
  end

  it "POST /bank_accounts allows two accounts at the same bank" do
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)

    post "/bank_accounts", params: { name: "Conta 1", compe: "001" }
    post "/bank_accounts", params: { name: "Conta 2", compe: "001" }

    expect(organization.bank_accounts.count).to eq(2)
  end

  it "POST /bank_accounts persists trimmed coordinates" do
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)

    post "/bank_accounts", params: { name: "Principal", compe: "001", coordinates: "  ag 1234  " }

    expect(organization.bank_accounts.last.coordinates).to eq("ag 1234")
    get "/setup?item=banks"
    expect(response.body).to include("ag 1234")
  end

  it "PATCH /bank_accounts/:id updates name and slug" do
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)
    bank_account = BankAccount.create_for(organization: organization, name: "Antiga", compe: "001")

    patch "/bank_accounts/#{bank_account.id}", params: { name: "Nova Conta" }

    expect(response).to have_http_status(:found)
    expect(response).to redirect_to("/setup?item=banks")
    bank_account.reload
    expect(bank_account.name).to eq("Nova Conta")
    expect(bank_account.slug).to eq("nova-conta")
  end

  it "POST and PATCH colliding slug return 422" do
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)
    BankAccount.create_for(organization: organization, name: "Café", compe: "001")

    post "/bank_accounts", params: { name: "Cafe", compe: "033" }
    expect(response).to have_http_status(:unprocessable_content)
    expect(organization.bank_accounts.count).to eq(1)

    other = BankAccount.create_for(organization: organization, name: "Outra", compe: "033")
    patch "/bank_accounts/#{other.id}", params: { name: "Cafe" }
    expect(response).to have_http_status(:unprocessable_content)
    expect(other.reload.name).to eq("Outra")
  end

  it "POST /bank_accounts empty slug returns 422" do
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)

    post "/bank_accounts", params: { name: "---", compe: "001" }

    expect(response).to have_http_status(:unprocessable_content)
    expect(organization.bank_accounts.count).to eq(0)
  end

  it "POST /bank_accounts unknown COMPE returns 422" do
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)

    post "/bank_accounts", params: { name: "Principal", compe: "999" }

    expect(response).to have_http_status(:unprocessable_content)
    expect(organization.bank_accounts.count).to eq(0)
  end

  it "unauthenticated POST /bank_accounts responds 302 to /login" do
    expect do
      post "/bank_accounts", params: { name: "Principal", compe: "001" }
    end.not_to change(BankAccount, :count)

    expect(response).to have_http_status(:found)
    expect(response).to redirect_to("/login")
  end

  it "PATCH /bank_accounts/:id to inactive keeps row and shows Inativa" do
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)
    bank_account = BankAccount.create_for(organization: organization, name: "Principal", compe: "001")

    patch "/bank_accounts/#{bank_account.id}", params: { active: false }

    expect(response).to have_http_status(:found)
    expect(response).to redirect_to("/setup?item=banks")
    expect(BankAccount.find(bank_account.id)).not_to be_active

    get "/setup?item=banks"
    expect(response.body).to include("Principal")
    expect(response.body).to include("Inativa")
  end

  it "PATCH active true names the reactivated account in the toast" do
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)
    bank_account = BankAccount.create_for(organization: organization, name: "Principal", compe: "001")
    bank_account.apply_from(active: false)

    patch "/bank_accounts/#{bank_account.id}", params: { active: true }

    get "/setup?item=banks"
    expect(response.body).to include("Principal")
    expect(response.body).not_to include("Inativa")
    expect(toast_node(response.body)["data-toast-kind"]).to eq("success")
    expect(toast_message(response.body)).to eq("Conta bancária reativada: Principal.")
  end

  it "DELETE /bank_accounts/:id returns 404 and keeps the row" do
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)
    bank_account = BankAccount.create_for(organization: organization, name: "Principal", compe: "001")

    delete "/bank_accounts/#{bank_account.id}"

    expect(response).to have_http_status(:not_found)
    expect(BankAccount.find(bank_account.id)).to eq(bank_account)
  end

  it "PATCH /bank_accounts/:id of another organization returns 404" do
    account, organization = plant_coordinator(email: "a@example.com", organization_name: "A")
    other = create_organization!(name: "B")
    bank_account = BankAccount.create_for(organization: other, name: "Alheia", compe: "001")
    sign_in_as(account, organization: organization)

    patch "/bank_accounts/#{bank_account.id}", params: { name: "Hacked" }

    expect(response).to have_http_status(:not_found)
    expect(bank_account.reload.name).to eq("Alheia")
  end

  it "submitter POST /bank_accounts persists no account and responds 404" do
    _coord, organization = plant_coordinator
    submitter, _ = plant_submitter(organization: organization)
    sign_in_as(submitter, organization: organization)

    expect do
      post "/bank_accounts", params: { name: "Conta Principal", compe: "001" }
    end.not_to change(BankAccount, :count)

    expect(response).to have_http_status(:not_found)
  end

  it "POST and PATCH persist normalized expected_auxiliary_statements, display them on /setup, and prefill edit textarea" do
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)

    post "/bank_accounts", params: {
      name: "Conta Principal",
      compe: "001",
      coordinates: "ag 1234",
      expected_auxiliary_statements: "  BB Rende Fácil \n\nFundo Reserva\nbb rende fácil"
    }

    expect(response).to have_http_status(:found)
    expect(response).to redirect_to("/setup?item=banks")
    bank_account = organization.bank_accounts.last
    expect(bank_account.expected_auxiliary_statements).to eq([ "BB Rende Fácil", "Fundo Reserva" ])

    get "/setup?item=banks"
    listed = row(response.body, "bank-account", bank_account_id: bank_account.id)
    expect(listed.text).to include("Auxiliares esperados: BB Rende Fácil, Fundo Reserva")

    get "/setup?edit=bank_account&bank_account_id=#{bank_account.id}"
    textarea = page_doc(response.body).at_css('textarea#expected_auxiliary_statements')
    expect(textarea).to be_present
    expect(textarea.text.sub(/\A\n/, "")).to eq("BB Rende Fácil\nFundo Reserva")

    patch "/bank_accounts/#{bank_account.id}", params: {
      name: "Conta Principal",
      compe: "001",
      expected_auxiliary_statements: "A" * 101
    }
    expect(response).to have_http_status(:unprocessable_content)
    expect(error_notice_text(response.body)).to eq(BankAccount::EXPECTED_AUXILIARY_TOO_LONG)
    expect(bank_account.reload.expected_auxiliary_statements).to eq([ "BB Rende Fácil", "Fundo Reserva" ])

    patch "/bank_accounts/#{bank_account.id}", params: {
      name: "Conta Principal",
      compe: "001",
      expected_auxiliary_statements: [ "  Aplicação A  ", "aplicação a", "Aplicação B" ]
    }
    expect(response).to have_http_status(:found)
    expect(bank_account.reload.expected_auxiliary_statements).to eq([ "Aplicação A", "Aplicação B" ])

    post "/bank_accounts", params: {
      name: "Conta Array",
      compe: "290",
      expected_auxiliary_statements: [ "Extrato Cartão", "  Extrato Cartão " ]
    }
    expect(response).to have_http_status(:found)
    expect(organization.bank_accounts.find_by!(name: "Conta Array").expected_auxiliary_statements)
      .to eq([ "Extrato Cartão" ])

    patch "/bank_accounts/#{bank_account.id}", params: {
      name: "Conta Principal",
      compe: "001",
      expected_auxiliary_statements: ""
    }
    expect(response).to have_http_status(:found)
    expect(bank_account.reload.expected_auxiliary_statements).to eq([])
  end
end
