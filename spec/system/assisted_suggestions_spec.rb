require "rails_helper"
require "capybara/cuprite"

RSpec.describe "Assisted suggestions workspace interaction", type: :system do
  let(:planted) { plant_coordinator(email: "coord@exemplo.org", organization_name: "ONG Match UI") }
  let(:account) { planted.first }
  let(:organization) { planted.last }
  let(:month_pair) { plant_month(organization, year_month: "2026-08") }
  let(:month) { month_pair.first }
  let(:statement) { month_pair.last }

  before do
    driven_by :cuprite, screen_size: [ 1440, 900 ], options: {
      browser_options: { "no-sandbox": nil }, process_timeout: 30, timeout: 20
    }
  end

  def sign_in_ui
    stub_google_oauth(email: account.email, uid: account.google_uid)
    visit "/auth/google_oauth2/callback"
    visit "/months/2026-08/matches"
  end

  it "fetches assisted suggestions on demand, confirms match with edited observation, and quick-fills exception (criteria 8-10)" do
    extra = ExtraExceptionKind.create_for(
      organization: organization,
      name: "Estacionamento",
      justification: "Vaga mensal sem nota fiscal."
    )
    p_match = plant_payment(statement, 20000, history: "Pix Marketplace")
    p_exc = plant_payment(statement, 9000, history: "Pix Ronei")
    doc = SupportingDocument.insert(
      organization: organization,
      account: account,
      kind: "recibo",
      amount: "150,00",
      date: "2026-08-10",
      payee: "Loja Real",
      context_caption: "Sinal pago por fora",
      photo: photo_jpg("loja.jpg")
    )

    AssistedSuggestionReader.current.respond(
      matches: [
        AssistedSuggestionReader::MatchProposal.new(
          payment_ids: [ p_match.id ],
          supporting_document_ids: [ doc.id ],
          reason: "Marketplace corresponde à Loja Real",
          draft_observation: "Sinal de R$ 50,00 pago por fora"
        )
      ],
      exceptions: [
        AssistedSuggestionReader::ExceptionProposal.new(
          payment_id: p_exc.id,
          exception_kind: nil,
          extra_exception_kind_id: extra.id,
          reason: "Aluguel de vaga recorrente"
        )
      ]
    )

    sign_in_ui
    expect(AssistedSuggestionReader.current.call_count).to eq(0)
    click_button "Buscar sugestões"

    expect(page).to have_css("[data-suggestion-reason]", text: "Marketplace corresponde à Loja Real")
    expect(find("#observation_match").value).to eq("Sinal de R$ 50,00 pago por fora")
    [ [ 1280, 900 ], [ 390, 844 ] ].each do |width, height|
      page.current_window.resize_to(width, height)
      expect(page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")).to eq(true)
    end
    page.current_window.resize_to(1280, 900)
    find("#observation_match").set("Sinal de R$ 50,00 confirmado")
    click_button "Confirmar casamento"

    expect(Match.count).to eq(1)
    expect(Match.first.observation).to eq("Sinal de R$ 50,00 confirmado")

    expect(page).to have_css("[data-exception-suggestion]", text: "Estacionamento")
    expect(page).to have_css("[data-exception-suggestion]", text: "Aluguel de vaga recorrente")
    [ [ 1280, 900 ], [ 390, 844 ] ].each do |width, height|
      page.current_window.resize_to(width, height)
      expect(page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")).to eq(true)
    end
    click_button "Preencher exceção"

    expect(p_exc.reload.missing_document?).to be(true)
    expect(page).to have_button("Marcar exceção")
    click_button "Marcar exceção"

    expect(p_exc.reload.extra_exception_kind_id).to eq(extra.id)
  end
end
