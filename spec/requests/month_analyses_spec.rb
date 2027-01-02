require "rails_helper"

RSpec.describe "Month analyses HTTP and 3-block review", type: :request do
  include ActiveJob::TestHelper

  let(:planted) { plant_coordinator(email: "coord@exemplo.org", organization_name: "ONG Análise") }
  let(:account) { planted.first }
  let(:organization) { planted.last }
  let(:month_pair) { plant_month(organization, year_month: "2026-08") }
  let(:month) { month_pair.first }
  let(:statement) { month_pair.last }

  def signed_in
    sign_in_as(account, organization: organization)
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

  it "enforces auth and org scope on all analysis routes (criterion 7)" do
    plant_payment(statement, 15000, history: "Pix")

    get "/months/2026-08/analysis"
    expect(response).to redirect_to("/login")

    submitter, = plant_submitter(organization: organization)
    sign_in_as(submitter, organization: organization)
    get "/months/2026-08/analysis"
    expect(response).to have_http_status(:not_found)
    post "/months/2026-08/analysis"
    expect(response).to have_http_status(:not_found)
    post "/months/2026-08/analysis/confirm_ready"
    expect(response).to have_http_status(:not_found)
    post "/months/2026-08/analysis/confirm_item"
    expect(response).to have_http_status(:not_found)

    other_acc, other_org = plant_coordinator(email: "other@exemplo.org", organization_name: "Outra")
    sign_in_as(other_acc, organization: other_org)
    get "/months/2026-08/analysis"
    expect(response).to have_http_status(:not_found)
  end

  it "shows Analisar mês com IA button on /months/:ym and Ver análise do mês after creation (criterion 7)" do
    signed_in
    plant_payment(statement, 15000, history: "Pix Teste")

    get "/months/2026-08"
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Analisar mês com IA")
    expect(response.body).to include("Casar pagamentos")
    expect(response.body).to include("Fechar para envio")

    MonthAnalysis.create!(month: month, status: "completed")
    get "/months/2026-08"
    expect(response.body).to include("Ver análise do mês")
  end

  it "POST /analysis enqueues job and GET renders polling status while queued or running (criterion 8)" do
    signed_in
    plant_payment(statement, 15000, history: "Pix Teste")

    expect {
      post "/months/2026-08/analysis"
    }.to have_enqueued_job(MonthAnalysisJob)

    expect(response).to redirect_to("/months/2026-08/analysis")
    follow_redirect!
    expect(response.body).to include('data-controller="analysis-poll"')
    expect(response.body).to include('data-analysis-poll-interval-ms-value="2000"')
    expect(response.body).to include("Analisando pagamentos e documentos")
  end

  it "renders 3 blocks, confirms Bloco 1 in batch, and confirms Bloco 2 individually with edited observation (criterion 9)" do
    signed_in
    p_ready = plant_payment(statement, 15000, history: "Pix Padaria")
    plant_doc(payee: "Padaria", amount: "150,00")

    p_less = plant_payment(statement, 30000, history: "Pix Cesar")
    d_less = plant_doc(payee: "Oficina", amount: "250,00")
    month.assisted_suggestions.create!(
      suggestion_type: "match",
      payment_ids: [ p_less.id ],
      supporting_document_ids: [ d_less.id ],
      reason: "Diferença de R$ 50,00",
      draft_observation: "Sinal pago por fora",
      confidence: "attention"
    )
    plant_payment(statement, 7000, history: "Pix Sem Nota")
    MonthAnalysis.create!(month: month, status: "completed")

    get "/months/2026-08/analysis"
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Prontos para confirmar")
    expect(response.body).to include("Precisam de atenção")
    expect(response.body).to include("Faltando documento")
    expect(response.body).to include("Sinal pago por fora")

    post "/months/2026-08/analysis/confirm_ready"
    expect(response).to redirect_to("/months/2026-08/analysis")
    expect(p_ready.reload.missing_document?).to be(false)
    expect(p_less.reload.missing_document?).to be(true)

    post "/months/2026-08/analysis/confirm_item", params: {
      item_kind: "match",
      payment_ids: [ p_less.id ],
      supporting_document_ids: [ d_less.id ],
      observation: "   "
    }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(Match::LESSER)

    post "/months/2026-08/analysis/confirm_item", params: {
      item_kind: "match",
      payment_ids: [ p_less.id ],
      supporting_document_ids: [ d_less.id ],
      observation: "Sinal confirmado"
    }
    expect(response).to redirect_to("/months/2026-08/analysis")
    expect(Match.last.observation).to eq("Sinal confirmado")
  end

  it "separates Pix proofs with rescue and discard, while keeping manual match label in matches (criterion 10)" do
    signed_in
    plant_payment(statement, 10000, history: "Pix Teste")
    pix_doc = plant_doc(payee: "Pix Loja", amount: "100,00", triage_status: "pix_proof")
    MonthAnalysis.create!(month: month, status: "completed")

    get "/months/2026-08/analysis"
    expect(response.body).to include("Comprovantes de transferência/Pix (triagem)")
    expect(response.body).to include("Resgatar para documentos")
    expect(response.body).to include("Descartar")

    get "/months/2026-08/matches"
    expect(response.body).to include("Comprovante Pix")

    patch "/supporting_documents/#{pix_doc.id}/triage", params: {
      triage_status: "document",
      return_to: "/months/2026-08/analysis"
    }
    expect(response).to redirect_to("/months/2026-08/analysis")
    expect(pix_doc.reload.pix_proof?).to be(false)

    patch "/supporting_documents/#{pix_doc.id}/triage", params: {
      triage_status: "pix_proof",
      return_to: "//evil.example/steal"
    }
    expect(response).to redirect_to("/supporting_documents")
    expect(pix_doc.reload.pix_proof?).to be(true)

    delete "/supporting_documents/#{pix_doc.id}", params: { return_to: "/months/2026-08/analysis" }
    expect(response).to redirect_to("/months/2026-08/analysis")
    expect(SupportingDocument.exists?(pix_doc.id)).to be(false)
  end

  it "rejects POST analysis actions on closed month with 422 (criterion 11)" do
    signed_in
    plant_payment(statement, 15000, history: "Pix")
    month.update!(closed: true)

    [
      "/months/2026-08/analysis",
      "/months/2026-08/analysis/confirm_ready",
      "/months/2026-08/analysis/confirm_item"
    ].each do |path|
      expect { post path }.not_to have_enqueued_job(MonthAnalysisJob)
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(Month::CLOSED)
    end
  end

  it "separates pix_proof documents into triage subsection on Sem mês (criterion 12)" do
    signed_in
    fiscal_doc = plant_doc(payee: "Padaria Fiscal", amount: "150,00")
    pix_doc = plant_doc(payee: "Pix Comprovante", amount: "80,00", triage_status: "pix_proof")

    get "/supporting_documents"
    expect(response).to have_http_status(:ok)
    html = Nokogiri::HTML5.parse(response.body)
    main_ids = html.css('[data-row="document"]').map { |row| row["data-document-id"] }
    pix_ids = html.css('[data-sem-mes-pix] [data-row="pix-proof"]').map { |row| row["data-document-id"] }
    expect(main_ids).to eq([ fiscal_doc.id.to_s ])
    expect(pix_ids).to eq([ pix_doc.id.to_s ])
    expect(html.at_css("[data-sem-mes-pix]").text).to include("Resgatar para documentos")
    expect(html.at_css("[data-sem-mes-pix]").text).to include("Excluir")

    patch "/supporting_documents/#{pix_doc.id}/triage", params: {
      triage_status: "document",
      return_to: "/supporting_documents"
    }
    expect(response).to redirect_to("/supporting_documents")
    get "/supporting_documents"
    html = Nokogiri::HTML5.parse(response.body)
    expect(html.at_css("[data-sem-mes-pix]")).to be_nil
    expect(html.css('[data-row="document"]').map { |row| row["data-document-id"] })
      .to contain_exactly(fiscal_doc.id.to_s, pix_doc.id.to_s)
  end

  it "enforces auth, closed/matched guards, invalid status, and backslash redirect guard on PATCH triage" do
    pix_doc = plant_doc(payee: "Pix Test", amount: "50,00", triage_status: "pix_proof")

    patch "/supporting_documents/#{pix_doc.id}/triage", params: { triage_status: "document" }
    expect(response).to redirect_to("/login")

    other_submitter, = plant_submitter(email: "sub2@exemplo.org", organization: organization)
    sign_in_as(other_submitter, organization: organization)
    patch "/supporting_documents/#{pix_doc.id}/triage", params: { triage_status: "document" }
    expect(response).to have_http_status(:not_found)

    signed_in
    patch "/supporting_documents/#{pix_doc.id}/triage", params: { triage_status: "invalid" }
    expect(response).to have_http_status(:unprocessable_content)

    patch "/supporting_documents/#{pix_doc.id}/triage", params: { triage_status: "document", return_to: "/\\evil.example" }
    expect(response).to redirect_to("/supporting_documents")

    [ "/\t/evil.example", "/\n/evil.example" ].each do |bad_return|
      patch "/supporting_documents/#{pix_doc.id}/triage", params: { triage_status: "document", return_to: bad_return }
      expect(response).to redirect_to("/supporting_documents")
    end

    month.update!(closed: true)
    MonthAnalysis.create!(month: month, status: "queued")
    get "/months/2026-08/analysis"
    expect(response.body).not_to include('data-controller="analysis-poll"')
  end

  it "displays pix_flagged_count when completed analysis separated Pix proofs (F9)" do
    signed_in
    plant_payment(statement, 15000, history: "Pix Teste")
    MonthAnalysis.create!(month: month, status: "completed", pix_flagged_count: 2)

    get "/months/2026-08/analysis"
    expect(response.body).to include("2 comprovantes de Pix separados na última análise.")
  end
end
