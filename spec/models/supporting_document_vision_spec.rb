require "rails_helper"

RSpec.describe "SupportingDocument vision fallback", type: :model do
  let(:planted) { plant_coordinator(email: "coord@exemplo.org", organization_name: "ONG Visão") }
  let(:account) { planted.first }
  let(:organization) { planted.last }

  def install_certificate(org)
    org.install_sefaz_certificate(file: sefaz_pfx, passphrase: "passphrase-secreta")
  end

  it "never calls VisionDocumentReader for an authorized XML (criterion 1)" do
    doc = SupportingDocument.identify(organization: organization, xml: authorized_xml("nfe.xml"))

    expect(doc.fields_locked?).to be(true)
    expect(doc.fields_origin).to eq(SupportingDocument::ORIGIN_UPLOADED_XML)
    expect(VisionDocumentReader.current.call_count).to eq(0)
  end

  it "never calls VisionDocumentReader when identified SEFAZ resolves a photo chave (criterion 1)" do
    install_certificate(organization)
    stub_photo_symbols("danfe-sefaz.jpg", chave: nfce_chave)
    SefazConsulta.current.set(nfce_chave, SefazConsulta::Xml.new(authorized_nfe_xml(chave: nfce_chave, vnf: "210.00", emit: "Loja Fiscal")))

    doc = SupportingDocument.identify(organization: organization, photo: photo_jpg("danfe-sefaz.jpg"))

    expect(doc.fields_locked?).to be(true)
    expect(doc.fields_origin).to eq(SupportingDocument::ORIGIN_IDENTIFIED)
    expect(doc.amount_cents).to eq(21000)
    expect(VisionDocumentReader.current.call_count).to eq(0)
  end

  it "skips VisionDocumentReader when deterministic PhotoFields or ReciboFields return a complete triple (criterion 2)" do
    stub_photo_fields("danfe-ocr.jpg", amount_cents: 15500, document_on: Date.new(2026, 5, 11), payee: "Padaria Central")
    nf_doc = SupportingDocument.identify(organization: organization, photo: photo_jpg("danfe-ocr.jpg"))
    expect(nf_doc.origin_stamp).to eq("Lido da foto")
    expect(VisionDocumentReader.current.call_count).to eq(0)

    stub_recibo_fields("recibo-ok.pdf", amount_cents: 15500, document_on: Date.new(2026, 6, 15), payee: "Padaria Central")
    rec_doc = SupportingDocument.identify(
      organization: organization,
      photo: pdf_upload("recibo-ok.pdf", text_pdf(padaria_recibo_text))
    )
    expect(rec_doc.origin_stamp).to eq("Lido da foto")
    expect(VisionDocumentReader.current.call_count).to eq(0)
  end

  it "falls back to VisionDocumentReader for JPEG receipt missed by local extractors (criterion 2)" do
    stub_vision_fields(
      "recibo-mao.jpg",
      kind: "recibo",
      amount_cents: 18500,
      document_on: Date.new(2026, 8, 12),
      payee: "João da Silva"
    )

    doc = SupportingDocument.identify(organization: organization, photo: photo_jpg("recibo-mao.jpg"))

    expect(VisionDocumentReader.current.call_count).to eq(1)
    expect(doc.kind).to eq("recibo")
    expect(doc.amount_cents).to eq(18500)
    expect(doc.document_on).to eq(Date.new(2026, 8, 12))
    expect(doc.payee).to eq("João da Silva")
    expect(doc.fields_origin).to eq(SupportingDocument::ORIGIN_PHOTO)
    expect(doc.origin_stamp).to eq("Lido da foto")
    expect(doc.fields_locked?).to be(false)
  end

  it "accepts partial vision extraction and keeps fields editable (criterion 4)" do
    stub_vision_fields(
      "parcial.jpg",
      kind: "recibo",
      amount_cents: 9900,
      document_on: Date.new(2026, 8, 20),
      payee: nil
    )

    doc = SupportingDocument.identify(organization: organization, photo: photo_jpg("parcial.jpg"))

    expect(doc.amount_cents).to eq(9900)
    expect(doc.document_on).to eq(Date.new(2026, 8, 20))
    expect(doc.payee).to be_nil
    expect(doc.fields_origin).to eq(SupportingDocument::ORIGIN_PHOTO)
    expect(doc.origin_stamp).to eq("Lido da foto")
    expect(doc.fields_locked?).to be(false)
  end

  it "escalates vision-extracted 44-digit chave to SEFAZ and locks when SEFAZ returns XML (criterion 4)" do
    install_certificate(organization)
    stub_vision_fields(
      "cupom-vision.jpg",
      kind: "nota_fiscal",
      amount_cents: 1000,
      document_on: Date.new(2026, 8, 1),
      payee: "Nome Errado",
      chave: nfce_chave
    )
    SefazConsulta.current.set(nfce_chave, SefazConsulta::Xml.new(authorized_nfe_xml(chave: nfce_chave, vnf: "299.90", emit: "Emitente Oficial")))

    doc = SupportingDocument.identify(organization: organization, photo: photo_jpg("cupom-vision.jpg"))

    expect(doc.kind).to eq("nota_fiscal")
    expect(doc.chave).to eq(nfce_chave)
    expect(doc.amount_cents).to eq(29990)
    expect(doc.payee).to eq("Emitente Oficial")
    expect(doc.fields_origin).to eq(SupportingDocument::ORIGIN_IDENTIFIED)
    expect(doc.fields_locked?).to be(true)
  end

  it "keeps vision fields and chave editable when SEFAZ fails or org has no certificate (criterion 4)" do
    stub_vision_fields(
      "cupom-sem-cert.jpg",
      kind: "nota_fiscal",
      amount_cents: 4500,
      document_on: Date.new(2026, 8, 10),
      payee: "Mercado Bom",
      chave: nfce_chave
    )

    doc = SupportingDocument.identify(organization: organization, photo: photo_jpg("cupom-sem-cert.jpg"))

    expect(doc.kind).to eq("nota_fiscal")
    expect(doc.chave).to eq(nfce_chave)
    expect(doc.amount_cents).to eq(4500)
    expect(doc.payee).to eq("Mercado Bom")
    expect(doc.fields_origin).to eq(SupportingDocument::ORIGIN_PHOTO)
    expect(doc.fields_locked?).to be(false)
  end

  it "degrades to manual typing when vision raises an error (criterion 5)" do
    VisionDocumentReader.current.fail_with("erro.jpg", RuntimeError.new("timeout"))

    doc = SupportingDocument.identify(organization: organization, photo: photo_jpg("erro.jpg"))

    expect(doc.errors).to be_empty
    expect(doc.kind).to eq("recibo")
    expect(doc.amount_cents).to be_nil
    expect(doc.fields_origin).to eq(SupportingDocument::ORIGIN_TYPED)
    expect(doc.origin_stamp).to eq("Digitado")
  end

  it "does not overwrite operator-submitted values with VisionDocumentReader on save (criterion 6)" do
    stub_vision_fields(
      "revisado.jpg",
      kind: "nota_fiscal",
      amount_cents: 99999,
      document_on: Date.new(2026, 1, 1),
      payee: "Errado Vision"
    )

    doc = SupportingDocument.insert(
      organization: organization,
      account: account,
      kind: "recibo",
      amount: "145,50",
      date: "2026-08-22",
      payee: "Revisado Operador",
      photo: photo_jpg("revisado.jpg")
    )

    expect(doc.errors).to be_empty
    expect(VisionDocumentReader.current.call_count).to eq(0)
    expect(doc.kind).to eq("recibo")
    expect(doc.amount_cents).to eq(14550)
    expect(doc.document_on).to eq(Date.new(2026, 8, 22))
    expect(doc.payee).to eq("Revisado Operador")
  end

  it "skips VisionDocumentReader when SefazConsulta returns Resumo (criterion 1)" do
    install_certificate(organization)
    stub_photo_symbols("danfe-resumo.jpg", chave: nfce_chave)
    SefazConsulta.current.set(
      nfce_chave,
      SefazConsulta::Resumo.new(amount_cents: 18000, payee: "Loja Resumo", document_on: Date.new(2026, 8, 9))
    )

    doc = SupportingDocument.identify(organization: organization, photo: photo_jpg("danfe-resumo.jpg"))

    expect(doc.fields_locked?).to be(true)
    expect(doc.fields_origin).to eq(SupportingDocument::ORIGIN_IDENTIFIED)
    expect(doc.amount_cents).to eq(18000)
    expect(VisionDocumentReader.current.call_count).to eq(0)
  end

  it "skips VisionDocumentReader when PublicNfceConsulta returns a complete triple (criterion 2)" do
    stub_photo_symbols("qr-publico.jpg", qr_url: nfce_qr_url)
    stub_public_fields(nfce_qr_url, amount_cents: 5500, payee: "Padaria QR", document_on: Date.new(2026, 8, 7))

    doc = SupportingDocument.identify(organization: organization, photo: photo_jpg("qr-publico.jpg"))

    expect(doc.fields_origin).to eq(SupportingDocument::ORIGIN_NFC_E_PUBLIC)
    expect(doc.amount_cents).to eq(5500)
    expect(VisionDocumentReader.current.call_count).to eq(0)
  end

  it "falls back to VisionDocumentReader when local PhotoFields returns an incomplete triple (criterion 2)" do
    stub_photo_fields("incompleto.jpg", amount_cents: 1200, document_on: nil, payee: nil)
    stub_vision_fields(
      "incompleto.jpg",
      kind: "recibo",
      amount_cents: 4200,
      document_on: Date.new(2026, 8, 16),
      payee: "Oficina Silva"
    )

    doc = SupportingDocument.identify(organization: organization, photo: photo_jpg("incompleto.jpg"))

    expect(VisionDocumentReader.current.call_count).to eq(1)
    expect(doc.amount_cents).to eq(4200)
    expect(doc.document_on).to eq(Date.new(2026, 8, 16))
    expect(doc.payee).to eq("Oficina Silva")
    expect(doc.fields_origin).to eq(SupportingDocument::ORIGIN_PHOTO)
  end

  it "escalates vision-extracted chave to SefazConsulta::Resumo and locks (criterion 4)" do
    install_certificate(organization)
    stub_vision_fields(
      "vision-resumo.jpg",
      kind: "nota_fiscal",
      amount_cents: 1000,
      document_on: Date.new(2026, 8, 1),
      payee: "Provisorio",
      chave: nfce_chave
    )
    SefazConsulta.current.set(
      nfce_chave,
      SefazConsulta::Resumo.new(amount_cents: 23450, payee: "Fiscal Resumo", document_on: Date.new(2026, 8, 14))
    )

    doc = SupportingDocument.identify(organization: organization, photo: photo_jpg("vision-resumo.jpg"))

    expect(doc.fields_locked?).to be(true)
    expect(doc.fields_origin).to eq(SupportingDocument::ORIGIN_IDENTIFIED)
    expect(doc.amount_cents).to eq(23450)
    expect(doc.payee).to eq("Fiscal Resumo")
  end

  it "keeps vision fields editable when org has a certificate and SEFAZ returns Error (criterion 4)" do
    install_certificate(organization)
    stub_vision_fields(
      "sefaz-erro.jpg",
      kind: "nota_fiscal",
      amount_cents: 7800,
      document_on: Date.new(2026, 8, 15),
      payee: "Loja Fallback",
      chave: nfce_chave
    )
    SefazConsulta.current.set(nfce_chave, SefazConsulta::Error.new)

    doc = SupportingDocument.identify(organization: organization, photo: photo_jpg("sefaz-erro.jpg"))

    expect(doc.fields_locked?).to be(false)
    expect(doc.fields_origin).to eq(SupportingDocument::ORIGIN_PHOTO)
    expect(doc.chave).to eq(nfce_chave)
    expect(doc.amount_cents).to eq(7800)
    expect(doc.payee).to eq("Loja Fallback")
  end

  it "does not auto-fill or auto-save missing required fields via vision on non-preview insert" do
    stub_vision_fields(
      "sem-revisao.jpg",
      kind: "recibo",
      amount_cents: 9900,
      document_on: Date.new(2026, 8, 22),
      payee: "Sem Revisao"
    )

    doc = SupportingDocument.insert(
      organization: organization,
      account: account,
      kind: "recibo",
      amount: "",
      date: "2026-08-22",
      payee: "Operador",
      photo: photo_jpg("sem-revisao.jpg")
    )

    expect(VisionDocumentReader.current.call_count).to eq(0)
    expect(doc.persisted?).to be(false)
    expect(doc.errors[:base]).to include(SupportingDocument::MISSING_FIELDS)
  end

  it "sets triage_status pix_proof when VisionDocumentReader flags pix_proof true (F7)" do
    stub_vision_fields("comprovante-pix.jpg", pix_proof: true)

    doc = SupportingDocument.identify(organization: organization, photo: photo_jpg("comprovante-pix.jpg"))

    expect(doc.pix_proof?).to be(true)
  end

  it "persists valid triage_status on insert and ignores invalid triage_status (F1)" do
    pix_doc = SupportingDocument.insert(
      organization: organization,
      account: account,
      kind: "recibo",
      amount: "120,00",
      date: "2026-08-22",
      payee: "Transferência Pix",
      photo: photo_jpg("pix-insert.jpg"),
      triage_status: "pix_proof"
    )
    expect(pix_doc.errors).to be_empty
    expect(pix_doc.reload.triage_status).to eq("pix_proof")

    fallback_doc = SupportingDocument.insert(
      organization: organization,
      account: account,
      kind: "recibo",
      amount: "80,00",
      date: "2026-08-23",
      payee: "Status Inválido",
      photo: photo_jpg("invalid-triage.jpg"),
      triage_status: "bogus"
    )
    expect(fallback_doc.errors).to be_empty
    expect(fallback_doc.reload.triage_status).to eq("document")
  end

  it "forces triage_status document for authorized XML even if pix_proof is passed (F1)" do
    doc = SupportingDocument.insert(
      organization: organization,
      account: account,
      kind: "nota_fiscal",
      amount: "100,00",
      date: "2026-08-22",
      payee: "Loja XML",
      xml: authorized_xml("nfe-triage.xml"),
      triage_status: "pix_proof"
    )

    expect(doc.errors).to be_empty
    expect(doc.fields_origin).to eq(SupportingDocument::ORIGIN_UPLOADED_XML)
    expect(doc.reload.triage_status).to eq("document")
  end
end
