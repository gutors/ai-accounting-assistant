require "rails_helper"

RSpec.describe "Supporting documents vision preview and batch save", type: :request do
  def signed_in
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)
    [ account, organization ]
  end

  def turbo_stream_accept
    { "ACCEPT" => "text/vnd.turbo-stream.html" }
  end

  def identify_stream_doc(body)
    fragment = Nokogiri::HTML5.fragment(body)
    templates = fragment.css("turbo-stream template").map(&:inner_html).join
    Nokogiri::HTML5.fragment(templates)
  end

  def origin_copy(doc, field)
    doc.at_css("[data-origin=#{field}]")&.text&.strip
  end

  it "POST identify renders full vision fields with Lido da foto, unlocked Tipo, and enabled submit (criterion 7, 9)" do
    signed_in
    stub_vision_fields(
      "recibo-cheio.jpg",
      kind: "recibo",
      amount_cents: 12500,
      document_on: Date.new(2026, 8, 14),
      payee: "Maria Souza"
    )

    post "/supporting_documents/identify", params: { file: photo_jpg("recibo-cheio.jpg") }, headers: turbo_stream_accept

    expect(response).to have_http_status(:ok)
    doc = identify_stream_doc(response.body)
    expect(doc.at_css("select#kind")["disabled"]).to be_nil
    expect(doc.at_css("input[type=hidden][name=kind]")).to be_nil
    expect(doc.at_css("select#kind option[selected]")["value"]).to eq("recibo")
    expect(doc.at_css("#amount")["value"]).to eq("125,00")
    expect(doc.at_css("#date")["value"]).to eq("2026-08-14")
    expect(doc.at_css("#payee")["value"]).to eq("Maria Souza")
    %w[amount date payee].each do |field|
      expect(origin_copy(doc, field)).to eq("Lido da foto")
      expect(doc.at_css("##{field}")["disabled"]).to be_nil
    end
    expect(doc.at_css('input[type="submit"][value="Incluir documento"]')["disabled"]).to be_nil
    expect(doc.text).not_to include("sem leitura nesta versão")
    expect(doc.at_css('[data-document-identify-target="chaveWrap"]')["class"]).to eq("hidden")
  end

  it "POST identify renders partial vision fields with submit disabled until completed (criterion 7)" do
    signed_in
    stub_vision_fields(
      "recibo-parcial.jpg",
      kind: "recibo",
      amount_cents: 8000,
      document_on: Date.new(2026, 8, 18),
      payee: nil
    )

    post "/supporting_documents/identify", params: { file: photo_jpg("recibo-parcial.jpg") }, headers: turbo_stream_accept

    expect(response).to have_http_status(:ok)
    doc = identify_stream_doc(response.body)
    expect(doc.at_css("#amount")["value"]).to eq("80,00")
    expect(doc.at_css("#date")["value"]).to eq("2026-08-18")
    expect(doc.at_css("#payee")["value"].to_s).to eq("")
    expect(origin_copy(doc, "amount")).to eq("Lido da foto")
    expect(origin_copy(doc, "date")).to eq("Lido da foto")
    expect(origin_copy(doc, "payee")).to eq("Digitado")
    expect(doc.at_css('input[type="submit"][value="Incluir documento"]')["disabled"]).to be_present
  end

  it "POST identify keeps select#kind disabled with hidden kind for locked authorized XML (criterion 9)" do
    signed_in

    post "/supporting_documents/identify", params: { file: authorized_xml("locked.xml") }, headers: turbo_stream_accept

    expect(response).to have_http_status(:ok)
    doc = identify_stream_doc(response.body)
    expect(doc.at_css("select#kind")["disabled"]).to be_present
    expect(doc.at_css("input[type=hidden][name=kind]")["value"]).to eq("nota_fiscal")
  end

  it "POST identify_batch returns full and partial vision items with Lido da foto and locked false (criterion 8)" do
    signed_in
    stub_vision_fields(
      "completo.jpg",
      kind: "nota_fiscal",
      amount_cents: 19990,
      document_on: Date.new(2026, 8, 5),
      payee: "Mercado Norte",
      chave: nfce_chave
    )
    stub_vision_fields(
      "parcial.jpg",
      kind: "recibo",
      amount_cents: 4500,
      document_on: nil,
      payee: "Carlos Motoboy"
    )

    post "/supporting_documents/identify_batch", params: {
      files: [ photo_jpg("completo.jpg"), photo_jpg("parcial.jpg") ]
    }

    expect(response).to have_http_status(:ok)
    items = response.parsed_body.fetch("items")
    expect(items.size).to eq(2)
    expect(items[0]).to include(
      "filename" => "completo.jpg",
      "ok" => true,
      "kind" => "nota_fiscal",
      "amount" => "199,90",
      "date" => "2026-08-05",
      "payee" => "Mercado Norte",
      "chave" => nfce_chave,
      "origin" => "Lido da foto",
      "locked" => false
    )
    expect(items[1]).to include(
      "filename" => "parcial.jpg",
      "ok" => true,
      "kind" => "recibo",
      "amount" => "45,00",
      "date" => "",
      "payee" => "Carlos Motoboy",
      "chave" => "",
      "origin" => "Lido da foto",
      "locked" => false
    )
  end

  it "POST batch persists operator-switched kind and chave on nota_fiscal while clearing chave on recibo (criterion 10)" do
    _account, organization = signed_in

    post "/supporting_documents/batch", params: {
      documents: [
        {
          file: photo_jpg("trocado-nf.jpg"),
          kind: "nota_fiscal",
          amount: "110,00",
          date: "2026-08-12",
          payee: "Papelaria Centro",
          chave: nfce_chave
        },
        {
          file: photo_jpg("trocado-recibo.jpg"),
          kind: "recibo",
          amount: "55,00",
          date: "2026-08-13",
          payee: "João Pintor",
          chave: nfce_chave
        }
      ]
    }

    expect(response).to have_http_status(:found)
    docs = organization.supporting_documents.order(:document_on)
    expect(docs.size).to eq(2)
    expect(docs[0].kind).to eq("nota_fiscal")
    expect(docs[0].chave).to eq(nfce_chave)
    expect(docs[1].kind).to eq("recibo")
    expect(docs[1].chave).to be_nil
  end

  it "POST identify_batch isolates a failing vision read to that file (criterion 11)" do
    signed_in
    VisionDocumentReader.current.fail_with("falha.jpg", Timeout::Error.new("timeout"))
    stub_vision_fields(
      "ok.jpg",
      kind: "recibo",
      amount_cents: 6500,
      document_on: Date.new(2026, 8, 19),
      payee: "Ana Costa"
    )

    post "/supporting_documents/identify_batch", params: {
      files: [ photo_jpg("falha.jpg"), photo_jpg("ok.jpg") ]
    }

    expect(response).to have_http_status(:ok)
    items = response.parsed_body.fetch("items")
    expect(items.size).to eq(2)
    expect(items[0]).to include(
      "filename" => "falha.jpg",
      "ok" => true,
      "amount" => "",
      "date" => "",
      "payee" => "",
      "origin" => "Digitado",
      "locked" => false
    )
    expect(items[1]).to include(
      "filename" => "ok.jpg",
      "ok" => true,
      "kind" => "recibo",
      "amount" => "65,00",
      "date" => "2026-08-19",
      "payee" => "Ana Costa",
      "origin" => "Lido da foto",
      "locked" => false
    )
  end

  it "POST supporting_documents rejects missing required fields with 422 and allows manual 302 when vision fails" do
    _account, organization = signed_in
    stub_vision_fields(
      "sem-valor.jpg",
      kind: "recibo",
      amount_cents: 9900,
      document_on: Date.new(2026, 8, 22),
      payee: "Auto"
    )

    post "/supporting_documents", params: {
      kind: "recibo",
      amount: "",
      date: "2026-08-22",
      payee: "Operador",
      photo: photo_jpg("sem-valor.jpg")
    }
    expect(response).to have_http_status(:unprocessable_content)
    expect(organization.supporting_documents.count).to eq(0)

    VisionDocumentReader.current.fail_with("manual.jpg", Timeout::Error.new("timeout"))
    post "/supporting_documents", params: {
      kind: "recibo",
      amount: "52,00",
      date: "2026-08-23",
      payee: "Manual Ok",
      photo: photo_jpg("manual.jpg")
    }
    expect(response).to have_http_status(:found)
    expect(organization.supporting_documents.find_by!(payee: "Manual Ok").amount_cents).to eq(5200)
  end

  it "POST identify emits hidden triage_status pix_proof and POST create persists it (F1)" do
    _account, organization = signed_in
    stub_vision_fields(
      "pix-unico.jpg",
      kind: "recibo",
      amount_cents: 15000,
      document_on: Date.new(2026, 8, 24),
      payee: "Pix Favorecido",
      pix_proof: true
    )

    post "/supporting_documents/identify", params: { file: photo_jpg("pix-unico.jpg") }, headers: turbo_stream_accept

    expect(response).to have_http_status(:ok)
    doc = identify_stream_doc(response.body)
    expect(doc.at_css('input[type=hidden][name=triage_status]')["value"]).to eq("pix_proof")

    post "/supporting_documents", params: {
      kind: "recibo",
      amount: "150,00",
      date: "2026-08-24",
      payee: "Pix Favorecido",
      triage_status: "pix_proof",
      photo: photo_jpg("pix-unico.jpg")
    }

    expect(response).to have_http_status(:found)
    saved = organization.supporting_documents.find_by!(payee: "Pix Favorecido")
    expect(saved.triage_status).to eq("pix_proof")
  end

  it "POST identify_batch returns triage_status and POST batch persists pix_proof per item (F1)" do
    _account, organization = signed_in
    stub_vision_fields(
      "pix-lote.jpg",
      kind: "recibo",
      amount_cents: 7500,
      document_on: Date.new(2026, 8, 25),
      payee: "Pix Lote",
      pix_proof: true
    )
    stub_vision_fields(
      "doc-normal.jpg",
      kind: "recibo",
      amount_cents: 9500,
      document_on: Date.new(2026, 8, 26),
      payee: "Doc Normal",
      pix_proof: false
    )

    post "/supporting_documents/identify_batch", params: {
      files: [ photo_jpg("pix-lote.jpg"), photo_jpg("doc-normal.jpg") ]
    }

    expect(response).to have_http_status(:ok)
    items = response.parsed_body.fetch("items")
    expect(items[0]).to include("filename" => "pix-lote.jpg", "triage_status" => "pix_proof")
    expect(items[1]).to include("filename" => "doc-normal.jpg", "triage_status" => "document")

    post "/supporting_documents/batch", params: {
      documents: [
        {
          file: photo_jpg("pix-lote.jpg"),
          kind: "recibo",
          amount: "75,00",
          date: "2026-08-25",
          payee: "Pix Lote",
          triage_status: "pix_proof"
        },
        {
          file: photo_jpg("doc-normal.jpg"),
          kind: "recibo",
          amount: "95,00",
          date: "2026-08-26",
          payee: "Doc Normal",
          triage_status: "document"
        }
      ]
    }

    expect(response).to have_http_status(:found)
    expect(organization.supporting_documents.find_by!(payee: "Pix Lote").triage_status).to eq("pix_proof")
    expect(organization.supporting_documents.find_by!(payee: "Doc Normal").triage_status).to eq("document")
  end
end
