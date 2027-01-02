require "rails_helper"

RSpec.describe "Assisted suggestions HTTP and workspace UI", type: :request do
  let(:planted) { plant_coordinator(email: "coord@exemplo.org", organization_name: "ONG Match") }
  let(:account) { planted.first }
  let(:organization) { planted.last }
  let(:month_pair) { plant_month(organization, year_month: "2026-08") }
  let(:month) { month_pair.first }
  let(:statement) { month_pair.last }

  def signed_in
    sign_in_as(account, organization: organization)
  end

  def plant_doc(payee:, amount:, context_caption: nil)
    SupportingDocument.insert(
      organization: organization,
      account: account,
      kind: "recibo",
      amount: amount,
      date: "2026-08-10",
      payee: payee,
      context_caption: context_caption,
      photo: photo_jpg("#{payee.parameterize}.jpg")
    )
  end

  it "enforces auth, org scope, and closed month on POST /months/:year_month/assisted_suggestions (criterion 7)" do
    plant_payment(statement, 15000, history: "Pix Teste")

    post "/months/2026-08/assisted_suggestions"
    expect(response).to redirect_to("/login")

    submitter, = plant_submitter(organization: organization)
    sign_in_as(submitter, organization: organization)
    post "/months/2026-08/assisted_suggestions"
    expect(response).to have_http_status(:not_found)

    other_account, = plant_coordinator(email: "other@exemplo.org", organization_name: "Outra")
    sign_in_as(other_account, organization: other_account.accesses.first.organization)
    post "/months/2026-08/assisted_suggestions"
    expect(response).to have_http_status(:not_found)

    signed_in
    month.update!(closed: true)
    post "/months/2026-08/assisted_suggestions", params: { screen: "matches" }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(Month::CLOSED)
    expect(response.body).to include("Casar pagamentos")
  end

  it "handles unavailable and zero-result refreshes and hides Buscar sugestões when closed (criterion 7-8)" do
    signed_in
    plant_payment(statement, 20000, history: "Pix Teste")

    AssistedSuggestionReader.current.unavailable!
    post "/months/2026-08/assisted_suggestions"
    expect(response).to redirect_to("/months/2026-08/matches")
    follow_redirect!
    expect(response.body).to include("indisponíveis no momento")

    AssistedSuggestionReader.current.respond(matches: [], exceptions: [])
    post "/months/2026-08/assisted_suggestions"
    expect(response).to redirect_to("/months/2026-08/matches")
    follow_redirect!
    expect(response.body).to include("Nenhuma sugestão adicional encontrada.")

    month.update!(closed: true)
    get "/months/2026-08/matches"
    expect(response.body).not_to include("Buscar sugestões")
  end

  it "redirects 302 preserving bank_account_id and shows toast on POST (criterion 7)" do
    signed_in
    payment = plant_payment(statement, 20000, history: "Pix Loja")
    doc = plant_doc(payee: "Loja Real", amount: "150,00")
    bank_account_id = statement.bank_account_id

    AssistedSuggestionReader.current.respond(
      matches: [
        AssistedSuggestionReader::MatchProposal.new(
          payment_ids: [ payment.id ],
          supporting_document_ids: [ doc.id ],
          reason: "Mesmo fornecedor pela legenda",
          draft_observation: "Sinal pago por fora"
        )
      ]
    )

    post "/months/2026-08/assisted_suggestions", params: { bank_account_id: bank_account_id }
    expect(response).to redirect_to("/months/2026-08/matches?bank_account_id=#{bank_account_id}")
    follow_redirect!
    expect(response.body).to include("1 sugestão de casamento atualizada.")
  end

  it "shows Buscar sugestões without IA jargon and never calls reader on GET (criterion 8)" do
    signed_in
    plant_payment(statement, 20000, history: "Pix Teste")

    get "/months/2026-08/matches"
    expect(response).to have_http_status(:ok)
    expect(AssistedSuggestionReader.current.call_count).to eq(0)
    expect(response.body).to include("Buscar sugestões")
    expect(response.body).not_to include("assistente de IA")
  end

  it "renders assisted match reason and open editable draft_observation on lesser-sum match (criterion 9)" do
    signed_in
    payment = plant_payment(statement, 20000, history: "Pix Cesar")
    doc = plant_doc(payee: "Loja Real", amount: "150,00")
    month.assisted_suggestions.create!(
      suggestion_type: "match",
      payment_ids: [ payment.id ],
      supporting_document_ids: [ doc.id ],
      reason: "Nome fantasia da loja na legenda",
      draft_observation: "Sinal de R$ 50,00 pago por fora"
    )

    get "/months/2026-08/matches"
    expect(response).to have_http_status(:ok)
    html = Nokogiri::HTML5.parse(response.body)
    expect(html.at_css("[data-suggestion-reason]").text).to include("Nome fantasia da loja na legenda")
    details = html.at_css("details.match-observation")
    expect(details["open"]).not_to be_nil
    expect(html.at_css("#observation_match").text).to eq("Sinal de R$ 50,00 pago por fora")
  end

  it "renders exception suggestion label, reason, and Preencher exceção quick-fill button (criterion 10)" do
    signed_in
    extra = ExtraExceptionKind.create_for(
      organization: organization,
      name: "Estacionamento",
      justification: "Vaga sem nota fiscal."
    )
    payment = plant_payment(statement, 9000, history: "Pix Ronei")
    month.assisted_suggestions.create!(
      suggestion_type: "exception",
      payment_ids: [ payment.id ],
      extra_exception_kind_id: extra.id,
      reason: "Aluguel mensal de vaga"
    )

    get "/months/2026-08/matches"
    expect(response).to have_http_status(:ok)
    html = Nokogiri::HTML5.parse(response.body)
    box = html.at_css("[data-exception-suggestion]")
    expect(box.text).to include("Estacionamento")
    expect(box.text).to include("Aluguel mensal de vaga")
    btn = box.at_css("button")
    expect(btn.text.strip).to eq("Preencher exceção")
    expect(btn["data-extra-id"]).to eq(extra.id.to_s)
  end

  it "preserves deterministic fallback unchanged when no assisted suggestions exist (criterion 11)" do
    signed_in
    plant_payment(statement, 20000, history: "Pix Padaria Central")
    plant_doc(payee: "Padaria Central", amount: "150,00")

    get "/months/2026-08/matches"
    expect(response).to have_http_status(:ok)
    html = Nokogiri::HTML5.parse(response.body)
    expect(html.at_css("[data-suggestion-reason]")).to be_nil
    expect(response.body).to include("Padaria Central")
  end

  it "keeps deterministic accountant_fee consistent with or without unrelated assisted suggestions (F4)" do
    signed_in
    organization.update!(accountant_presentation_name: "Ana", accountant_pix_key: "chave-pix")
    plant_payment(statement, 50000, history: "Pix enviado chave-pix")
    plant_doc(payee: "Padaria Central", amount: "200,00")

    get "/months/2026-08/matches"
    expect(response.body).to include("Honorário do contador")

    other_pay = plant_payment(statement, 9000, history: "Pix Outro")
    other_doc = plant_doc(payee: "Outro", amount: "85,00")
    month.assisted_suggestions.create!(
      suggestion_type: "match",
      payment_ids: [ other_pay.id ],
      supporting_document_ids: [ other_doc.id ],
      reason: "Não relacionado"
    )

    get "/months/2026-08/matches"
    expect(response.body).to include("Honorário do contador")
  end
end
