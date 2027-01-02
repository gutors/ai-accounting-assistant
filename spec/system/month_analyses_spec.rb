require "rails_helper"
require "capybara/cuprite"

RSpec.describe "Month analyses 3-block UI flow", type: :system do
  let(:planted) { plant_coordinator(email: "coord@exemplo.org", organization_name: "ONG Análise UI") }
  let(:account) { planted.first }
  let(:organization) { planted.last }
  let(:month_pair) { plant_month(organization, year_month: "2026-08") }
  let(:month) { month_pair.first }
  let(:statement) { month_pair.last }

  before do
    driven_by :cuprite, screen_size: [ 1280, 900 ], options: {
      browser_options: { "no-sandbox": nil }, process_timeout: 30, timeout: 20
    }
    stub_google_oauth(email: account.email, uid: account.google_uid)
    visit "/auth/google_oauth2/callback"
  end

  def plant_doc(payee:, amount:, triage_status: "document")
    doc = SupportingDocument.insert(
      organization: organization,
      account: account,
      kind: "recibo",
      amount: amount,
      date: "2026-08-10",
      payee: payee,
      photo: photo_jpg("#{payee.parameterize}.jpg")
    )
    doc.update!(triage_status: triage_status)
    doc
  end

  it "runs 3-block review, confirms Bloco 1 in batch, edits Bloco 2 observation, and rescues Pix proof (criteria 8-10)" do
    p_ready = plant_payment(statement, 15000, history: "Pix Padaria")
    plant_doc(payee: "Padaria", amount: "150,00")

    p_less = plant_payment(statement, 30000, history: "Pix Cesar")
    d_less = plant_doc(payee: "Oficina", amount: "250,00")
    pix_doc = plant_doc(payee: "Comprovante Pix Banco", amount: "80,00", triage_status: "pix_proof")

    month.assisted_suggestions.create!(
      suggestion_type: "match",
      payment_ids: [ p_less.id ],
      supporting_document_ids: [ d_less.id ],
      reason: "Diferença de R$ 50,00",
      draft_observation: "Sinal pago por fora",
      confidence: "attention"
    )
    MonthAnalysis.create!(month: month, status: "completed")

    visit "/months/2026-08/analysis"

    expect(page).to have_content("Prontos para confirmar")
    expect(page).to have_content("Precisam de atenção")
    expect(page).to have_content("Faltando documento")
    expect(page).to have_content("Comprovantes de transferência/Pix (triagem)")

    [ [ 1280, 900 ], [ 390, 844 ] ].each do |width, height|
      page.current_window.resize_to(width, height)
      expect(page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")).to eq(true)
    end
    page.current_window.resize_to(1280, 900)

    visit "/months/2026-08"
    [ [ 1280, 900 ], [ 390, 844 ] ].each do |width, height|
      page.current_window.resize_to(width, height)
      expect(page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")).to eq(true)
    end

    visit "/supporting_documents"
    expect(page).to have_css("[data-sem-mes-pix]", text: "Comprovante Pix Banco")
    [ [ 1280, 900 ], [ 390, 844 ] ].each do |width, height|
      page.current_window.resize_to(width, height)
      expect(page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")).to eq(true)
    end
    page.current_window.resize_to(1280, 900)

    visit "/months/2026-08/analysis"
    click_button "Confirmar todos os prontos (1)"
    expect(p_ready.reload.missing_document?).to be(false)
    expect(p_less.reload.missing_document?).to be(true)

    fill_in "Observação", with: "Sinal de R$ 50,00 confirmado"
    click_button "Confirmar casamento"
    expect(Match.last.observation).to eq("Sinal de R$ 50,00 confirmado")

    click_button "Resgatar para documentos"
    expect(pix_doc.reload.pix_proof?).to be(false)
  end
end
