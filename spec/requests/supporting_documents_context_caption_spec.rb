require "rails_helper"

RSpec.describe "Supporting documents context caption", type: :request do
  def signed_coordinator
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)
    [ account, organization ]
  end

  def signed_submitter
    _coord, organization = plant_coordinator
    account, _access = plant_submitter(organization: organization)
    sign_in_as(account, organization: organization)
    [ account, organization ]
  end

  def plant_doc(organization, account, **overrides)
    SupportingDocument.insert(
      **{
        organization: organization,
        account: account,
        kind: "recibo",
        amount: "155,00",
        date: "2026-05-11",
        payee: "Padaria Central",
        photo: photo_jpg
      }.merge(overrides)
    )
  end

  def recibo_params(**extra)
    {
      kind: "recibo",
      amount: "155,00",
      date: "2026-05-11",
      payee: "Padaria Central",
      photo: photo_jpg
    }.merge(extra)
  end

  def nfe_chave
    "43260511222333000181550010000000011123456781"
  end

  describe "POST /supporting_documents (Criteria 1-3)" do
    it "redirects unauthenticated POST to /login" do
      post "/supporting_documents", params: recibo_params(context_caption: "Pgto Cesar 3 notas")

      expect(response).to have_http_status(:found)
      expect(response).to redirect_to("/login")
    end

    it "persists trimmed context_caption and web intake_channel for coordinator" do
      signed_coordinator

      post "/supporting_documents", params: recibo_params(context_caption: "  Pgto Cesar 3 notas  ")

      expect(response).to have_http_status(:found)
      expect(response).to redirect_to("/supporting_documents")
      doc = SupportingDocument.last
      expect(doc.context_caption).to eq("Pgto Cesar 3 notas")
      expect(doc.intake_channel).to eq("web")
      expect(doc.observation).to be_nil
    end

    it "persists trimmed context_caption and web intake_channel for submitter" do
      signed_submitter

      post "/supporting_documents", params: recibo_params(context_caption: "  Pgto Cesar 3 notas  ")

      expect(response).to have_http_status(:found)
      expect(response).to redirect_to("/supporting_documents")
      doc = SupportingDocument.last
      expect(doc.context_caption).to eq("Pgto Cesar 3 notas")
      expect(doc.intake_channel).to eq("web")
      expect(doc.observation).to be_nil
    end

    it "accepts 500-char context_caption and rejects 501-char with 422" do
      signed_submitter

      post "/supporting_documents", params: recibo_params(context_caption: "x" * 500)
      expect(response).to have_http_status(:found)
      expect(SupportingDocument.last.context_caption.length).to eq(500)

      post "/supporting_documents", params: recibo_params(context_caption: "x" * 501)
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Legenda de contexto pode ter no máximo 500 caracteres")
    end

    it "persists context_caption on authorized NF-e XML without overwriting fiscal fields" do
      signed_submitter
      xml_file = authorized_xml("proc-nfe.xml", emit: "Cartório Central", vnf: "310.00", dhemi: "2026-05-14T10:00:00-03:00", chave: nfe_chave)

      post "/supporting_documents", params: {
        kind: "nota_fiscal",
        amount: "10,00",
        date: "2026-05-01",
        payee: "Errado",
        context_caption: "Notas leo cartório",
        xml: xml_file
      }

      expect(response).to have_http_status(:found)
      doc = SupportingDocument.last
      expect(doc.context_caption).to eq("Notas leo cartório")
      expect(doc.fields_origin).to eq("uploaded_xml")
      expect(doc.amount_cents).to eq(31000)
      expect(doc.document_on).to eq(Date.new(2026, 5, 14))
      expect(doc.payee).to eq("Cartório Central")
    end

    it "echoes typed context_caption in _insert_book when POST fails with 422" do
      signed_submitter

      post "/supporting_documents", params: {
        kind: "recibo",
        amount: "",
        date: "2026-05-11",
        payee: "Padaria Central",
        context_caption: "Pgto Cesar 3 notas",
        observation: "Obs mantida",
        photo: photo_jpg
      }

      expect(response).to have_http_status(:unprocessable_content)
      doc = page_doc(response.body)
      textarea = doc.at_css("textarea#context_caption")
      expect(textarea).to be_present
      expect(textarea.text.strip).to eq("Pgto Cesar 3 notas")
    end
  end

  describe "GET /supporting_documents/:id/edit and PATCH /supporting_documents/:id (Criteria 4-5)" do
    it "allows coordinator to update web context_caption without altering observation" do
      account, organization = signed_coordinator
      doc = plant_doc(
        organization,
        account,
        payee: "Padaria Central",
        amount: "155,00",
        observation: "Obs formal",
        context_caption: "Legenda inicial"
      )

      get "/supporting_documents/#{doc.id}/edit"
      expect(response).to have_http_status(:ok)
      parsed = page_doc(response.body)
      expect(parsed.at_css("label[for='context_caption']").text.strip).to eq("Legenda de contexto (opcional)")
      expect(parsed.at_css("textarea#context_caption")["disabled"]).to be_nil

      patch "/supporting_documents/#{doc.id}", params: { context_caption: "Legenda revisada" }

      expect(response).to have_http_status(:found)
      expect(response).to redirect_to("/supporting_documents")
      expect(doc.reload.context_caption).to eq("Legenda revisada")
      expect(doc.observation).to eq("Obs formal")
    end

    it "allows owning submitter to update web context_caption when document has no month" do
      submitter, organization = signed_submitter
      doc = plant_doc(
        organization,
        submitter,
        payee: "Padaria Central",
        amount: "155,00",
        context_caption: "Legenda inicial"
      )

      patch "/supporting_documents/#{doc.id}", params: { context_caption: "Legenda do submitter" }

      expect(response).to have_http_status(:found)
      expect(doc.reload.context_caption).to eq("Legenda do submitter")
    end

    it "returns 404 when non-owner submitter attempts to PATCH another submitter's document" do
      _coord, organization = plant_coordinator
      owner, _ = plant_submitter(organization: organization, email: "owner@example.com")
      other, _ = plant_submitter(organization: organization, email: "other@example.com")
      doc = plant_doc(organization, owner, payee: "Padaria Central", amount: "155,00", context_caption: "Original")
      sign_in_as(other, organization: organization)

      patch "/supporting_documents/#{doc.id}", params: { context_caption: "Invasao" }

      expect(response).to have_http_status(:not_found)
      expect(doc.reload.context_caption).to eq("Original")
    end

    it "returns 422 Mês fechado when updating context_caption on a closed-month document" do
      account, organization = signed_coordinator
      month, _statement = plant_month(organization)
      doc = plant_doc(organization, account, payee: "Padaria Central", amount: "155,00", context_caption: "Legenda preservada")
      doc.update!(month: month)
      month.update!(closed: true)

      patch "/supporting_documents/#{doc.id}", params: { context_caption: "Alteracao indevida" }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Mês fechado")
      expect(doc.reload.context_caption).to eq("Legenda preservada")
    end

    it "renders disabled Legenda original (WhatsApp) on edit and rejects PATCH changes to context_caption while allowing observation" do
      account, organization = signed_coordinator
      doc = SupportingDocument.insert(
        organization: organization,
        account: account,
        kind: "recibo",
        amount: "155,00",
        date: "2026-05-11",
        payee: "Padaria Central",
        context_caption: "Sinal pagamento César 27/08",
        intake_channel: SupportingDocument::CHANNEL_WHATSAPP,
        photo: photo_jpg
      )

      get "/supporting_documents/#{doc.id}/edit"
      expect(response).to have_http_status(:ok)
      parsed = page_doc(response.body)
      expect(parsed.at_css("label[for='context_caption']").text.strip).to eq("Legenda original (WhatsApp)")
      caption_field = parsed.at_css("textarea#context_caption")
      expect(caption_field["disabled"]).to be_present
      expect(caption_field.text.strip).to eq("Sinal pagamento César 27/08")
      expect(parsed.at_css("textarea#observation")["disabled"]).to be_nil

      patch "/supporting_documents/#{doc.id}", params: { context_caption: "Nova legenda" }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("A legenda original enviada por outro canal não pode ser alterada")
      expect(doc.reload.context_caption).to eq("Sinal pagamento César 27/08")

      patch "/supporting_documents/#{doc.id}", params: { observation: "Nota do coordenador" }
      expect(response).to have_http_status(:found)
      expect(doc.reload.observation).to eq("Nota do coordenador")
      expect(doc.context_caption).to eq("Sinal pagamento César 27/08")
    end

    it "allows coordinator to update web context_caption on an open-month document" do
      account, organization = signed_coordinator
      month, _statement = plant_month(organization)
      doc = plant_doc(organization, account, payee: "Padaria Central", amount: "155,00", context_caption: "Antes")
      doc.update!(month: month)

      patch "/supporting_documents/#{doc.id}", params: { context_caption: "  Atualizada em mês aberto  " }

      expect(response).to have_http_status(:found)
      expect(response).to redirect_to("/supporting_documents")
      expect(doc.reload.context_caption).to eq("Atualizada em mês aberto")
    end

    it "returns 422 when PATCH context_caption exceeds 500 characters" do
      account, organization = signed_coordinator
      doc = plant_doc(organization, account, payee: "Padaria Central", amount: "155,00", context_caption: "Original")

      patch "/supporting_documents/#{doc.id}", params: { context_caption: "z" * 501 }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Legenda de contexto pode ter no máximo 500 caracteres")
      expect(doc.reload.context_caption).to eq("Original")
    end

    it "clears context_caption to nil when PATCH submits blank caption on a web document" do
      account, organization = signed_coordinator
      doc = plant_doc(organization, account, payee: "Padaria Central", amount: "155,00", context_caption: "Apagar")

      patch "/supporting_documents/#{doc.id}", params: { context_caption: "   " }

      expect(response).to have_http_status(:found)
      expect(doc.reload.context_caption).to be_nil
    end

    it "returns 422 HAS_MONTH when owning submitter PATCHes context_caption on a document in a month" do
      submitter, organization = signed_submitter
      month, _statement = plant_month(organization)
      doc = plant_doc(organization, submitter, payee: "Padaria Central", amount: "155,00", context_caption: "Original")
      doc.update!(month: month)

      patch "/supporting_documents/#{doc.id}", params: { context_caption: "Alteracao bloqueada" }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(SupportingDocument::HAS_MONTH)
      expect(doc.reload.context_caption).to eq("Original")
    end

    it "returns 404 when a coordinator from another organization PATCHes context_caption" do
      owner_coord, owner_org = plant_coordinator(email: "owner-org@example.com")
      doc = plant_doc(owner_org, owner_coord, payee: "Padaria Central", amount: "155,00", context_caption: "Original")
      other_coord, other_org = plant_coordinator(email: "other-org@example.com", organization_name: "Outra ONG")
      sign_in_as(other_coord, organization: other_org)

      patch "/supporting_documents/#{doc.id}", params: { context_caption: "Cross org" }

      expect(response).to have_http_status(:not_found)
      expect(doc.reload.context_caption).to eq("Original")
    end

    it "redirects unauthenticated PATCH /supporting_documents/:id to /login" do
      account, organization = plant_coordinator
      doc = plant_doc(organization, account, payee: "Padaria Central", amount: "155,00", context_caption: "Original")

      patch "/supporting_documents/#{doc.id}", params: { context_caption: "Anonimo" }

      expect(response).to have_http_status(:found)
      expect(response).to redirect_to("/login")
      expect(doc.reload.context_caption).to eq("Original")
    end
  end

  describe "POST /supporting_documents/batch (Criterion 8)" do
    it "applies batch_caption fallback and preserves per-item context_caption override" do
      signed_coordinator

      post "/supporting_documents/batch", params: {
        batch_caption: "Pgto Cesar 3 notas",
        documents: [
          {
            kind: "recibo",
            amount: "100,00",
            date: "2026-05-10",
            payee: "Padaria Central",
            file: photo_named("nota1.jpg")
          },
          {
            kind: "recibo",
            amount: "55,00",
            date: "2026-05-11",
            payee: "Posto Shell",
            context_caption: "Cupom combustível",
            file: photo_named("nota2.jpg")
          }
        ]
      }

      expect(response).to have_http_status(:found)
      docs = SupportingDocument.order(:id).to_a
      expect(docs.size).to eq(2)
      expect(docs[0].context_caption).to eq("Pgto Cesar 3 notas")
      expect(docs[0].intake_channel).to eq("web")
      expect(docs[1].context_caption).to eq("Cupom combustível")
      expect(docs[1].intake_channel).to eq("web")
    end

    it "returns 422 and persists 0 documents when batch_caption exceeds 500 characters" do
      signed_coordinator

      post "/supporting_documents/batch", params: {
        batch_caption: "c" * 501,
        documents: [
          {
            kind: "recibo",
            amount: "100,00",
            date: "2026-05-10",
            payee: "Padaria Central",
            file: photo_named("nota1.jpg")
          }
        ]
      }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Legenda de contexto pode ter no máximo 500 caracteres")
      expect(SupportingDocument.count).to eq(0)
    end

    it "returns 404 for submitter POST /supporting_documents/batch" do
      signed_submitter

      post "/supporting_documents/batch", params: {
        batch_caption: "Pgto Cesar 3 notas",
        documents: [
          {
            kind: "recibo",
            amount: "100,00",
            date: "2026-05-10",
            payee: "Padaria Central",
            file: photo_named("nota1.jpg")
          }
        ]
      }

      expect(response).to have_http_status(:not_found)
      expect(SupportingDocument.count).to eq(0)
    end

    it "redirects unauthenticated POST /supporting_documents/batch to /login" do
      post "/supporting_documents/batch", params: { batch_caption: "Pgto Cesar 3 notas" }

      expect(response).to have_http_status(:found)
      expect(response).to redirect_to("/login")
    end
  end

  describe "Display across lists, month pool, and match workspace (Criteria 11-13)" do
    it "displays Legenda separately from observation in Sem mês for coordinator and submitter (Criterion 11)" do
      coord, organization = signed_coordinator
      submitter, _ = plant_submitter(organization: organization)
      doc = plant_doc(
        organization,
        submitter,
        payee: "Padaria Central",
        amount: "155,00",
        context_caption: "Pgto Cesar 3 notas",
        observation: "Obs formal do contador"
      )

      [ coord, submitter ].each do |operator|
        sign_in_as(operator, organization: organization)
        get "/supporting_documents"

        expect(response).to have_http_status(:ok)
        row = page_doc(response.body).at_css("li[data-row='document'][data-document-id='#{doc.id}']")
        expect(row).to be_present
        caption_node = row.at_css("[data-document-caption]")
        expect(caption_node.text.strip).to eq("Legenda: Pgto Cesar 3 notas")
        expect(row.text).to include("Obs formal do contador")
        expect(caption_node.text).not_to include("Obs formal do contador")
      end
    end

    it "displays Legenda on pool document row in GET /months/2026-05 after accounts confirmed (Criterion 12)" do
      account, organization = signed_coordinator
      month, _statement = plant_month(organization)
      month.update!(accounts_confirmed: true)
      doc = plant_doc(
        organization,
        account,
        payee: "Papelaria Central",
        amount: "155,00",
        context_caption: "Pgto Cesar 3 notas"
      )

      get "/months/#{month.year_month}"

      expect(response).to have_http_status(:ok)
      row = page_doc(response.body).at_css("li[data-row='pool-document'][data-document-id='#{doc.id}']")
      expect(row).to be_present
      expect(row.at_css("[data-document-caption]").text.strip).to eq("Legenda: Pgto Cesar 3 notas")
    end

    it "displays Legenda in match picker and confirmed match details while preserving lesser-sum observation rule (Criterion 13)" do
      account, organization = signed_coordinator
      month, statement = plant_month(organization)
      month.update!(accounts_confirmed: true)
      open_payment = plant_payment(statement, 20000, history: "PIX CESAR")
      confirmed_payment = plant_payment(statement, 15500, history: "PIX CARTORIO")
      open_doc = plant_doc(
        organization,
        account,
        payee: "Loja do Cesar",
        amount: "100,00",
        context_caption: "Pgto Cesar 3 notas"
      )
      confirmed_doc = plant_doc(
        organization,
        account,
        payee: "Cartório Central",
        amount: "155,00",
        context_caption: "Notas leo cartório"
      )
      Match.confirm(month: month, payments: [ confirmed_payment ], supporting_documents: [ confirmed_doc ])

      get "/months/#{month.year_month}/matches"

      expect(response).to have_http_status(:ok)
      parsed = page_doc(response.body)
      picker_row = parsed.at_css("[data-row='pool-document'][data-document-id='#{open_doc.id}'] .match-row-content")
      expect(picker_row).to be_present
      expect(picker_row.at_css("[data-document-caption]").text.strip).to eq("Legenda: Pgto Cesar 3 notas")

      details_text = parsed.at_css(".match-details").text
      expect(details_text).to include("Cartório Central")
      expect(details_text).to include("Legenda: Notas leo cartório")

      post "/months/#{month.year_month}/matches", params: {
        screen: "matches",
        payment_ids: [ open_payment.id ],
        supporting_document_ids: [ open_doc.id ],
        observation: ""
      }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(Match::LESSER)
    end
  end
end
