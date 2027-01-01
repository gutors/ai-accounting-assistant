require "rails_helper"
require "capybara/cuprite"

RSpec.describe "Auxiliary statements UI", type: :system do
  before do
    driven_by :cuprite, screen_size: [ 1280, 900 ], options: {
      browser_options: { "no-sandbox": nil },
      process_timeout: 30,
      timeout: 20
    }
  end

  def sign_in_through_google(account)
    stub_google_oauth(email: account.email, uid: account.google_uid)
    visit "/auth/google_oauth2/callback"
    expect(page).to have_css("header nav")
  end

  def expect_no_horizontal_overflow
    overflow = page.evaluate_script("document.documentElement.scrollWidth > window.innerWidth")
    expect(overflow).to eq(false)
  end

  it "supports 1-click attach on Esperado row, removal back to Esperado, and zero overflow on desktop and mobile" do
    account, organization = plant_coordinator
    month, _statement = plant_month(organization)
    bank_account = organization.bank_accounts.first
    bank_account.apply_from(expected_auxiliary_statements: [ "BB Rende Fácil", "Fundo Reserva" ])
    sign_in_through_google(account)

    visit "/setup?item=banks"
    expect(page).to have_text("Auxiliares esperados: BB Rende Fácil, Fundo Reserva")
    expect_no_horizontal_overflow

    page.current_window.resize_to(390, 844)
    expect_no_horizontal_overflow

    page.current_window.resize_to(1280, 900)
    visit "/months/#{month.year_month}"
    expect(page).to have_css("details#month-auxiliary-statements.aux-fold[open]")
    expect(page).to have_css('li[data-row="auxiliary-statement"][data-status="expected"]', text: "BB Rende Fácil")
    expect_no_horizontal_overflow

    pdf_fixture = Rails.root.join("spec/fixtures/files/extrato-maio-2026.pdf").to_s
    within('li[data-row="auxiliary-statement"][data-status="expected"]', text: "BB Rende Fácil") do
      find('input[type="file"][name="pdf"]', visible: :all).attach_file(pdf_fixture)
    end

    expect(page).to have_css('li[data-row="auxiliary-statement"][data-status="attached"]', text: "BB Rende Fácil")
    expect(page).to have_text("extratos/extrato-conta-principal-bb-rende-facil.pdf")
    expect_no_horizontal_overflow

    page.current_window.resize_to(390, 844)
    expect_no_horizontal_overflow

    page.current_window.resize_to(1280, 900)
    accept_confirm do
      within('li[data-row="auxiliary-statement"][data-status="attached"]', text: "BB Rende Fácil") do
        find('button[aria-label="Remover PDF de BB Rende Fácil"]').click
      end
    end

    expect(page).to have_css('li[data-row="auxiliary-statement"][data-status="expected"]', text: "BB Rende Fácil")
    expect(page).not_to have_css('li[data-row="auxiliary-statement"][data-status="attached"]', text: "BB Rende Fácil")
  end
end
