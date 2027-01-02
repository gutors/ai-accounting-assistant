require "rails_helper"

RSpec.describe "SupportingDocument context caption", type: :model do
  def organization
    @organization ||= create_organization!(name: "ONG Legenda")
  end

  def account
    @account ||= Account.create!(email: "coord@example.com", google_uid: "uid-coord-caption")
  end

  def insert_doc(**overrides)
    SupportingDocument.insert(
      **{
        organization: organization,
        account: account,
        kind: "recibo",
        amount: "155,00",
        date: "2026-05-11",
        payee: "Padaria Central",
        photo: photo_jpg,
        xml: nil
      }.merge(overrides)
    )
  end

  def nfe_chave
    "43260511222333000181550010000000011123456781"
  end

  def install_a1
    organization.install_sefaz_certificate(file: sefaz_pfx, passphrase: "passphrase-secreta")
  end

  describe "Criterion 1: trimming, defaults, and length limits" do
    it "strips whitespace, defaults intake_channel to web, and keeps observation separate" do
      doc = insert_doc(context_caption: "  Pgto Cesar 3 notas  ")

      expect(doc).to be_persisted
      expect(doc.errors).to be_empty
      expect(doc.context_caption).to eq("Pgto Cesar 3 notas")
      expect(doc.intake_channel).to eq(SupportingDocument::CHANNEL_WEB)
      expect(doc.observation).to be_nil
      expect(doc.context_caption_locked?).to eq(false)
      expect(doc.context_caption_edit_label).to eq("Legenda de contexto (opcional)")
    end

    it "persists blank or whitespace-only context_caption as nil" do
      blank_doc = insert_doc(context_caption: "   \n\t  ")

      expect(blank_doc).to be_persisted
      expect(blank_doc.context_caption).to be_nil
    end

    it "accepts context_caption with exactly 500 characters" do
      caption = "a" * SupportingDocument::CONTEXT_CAPTION_MAX
      doc = insert_doc(context_caption: caption)

      expect(doc).to be_persisted
      expect(doc.context_caption).to eq(caption)
    end

    it "rejects context_caption with 501 characters" do
      doc = insert_doc(context_caption: "a" * (SupportingDocument::CONTEXT_CAPTION_MAX + 1))

      expect(doc).not_to be_persisted
      expect(doc.errors[:base]).to include("Legenda de contexto pode ter no máximo 500 caracteres")
    end

    it "rejects unknown intake_channel values" do
      doc = insert_doc(intake_channel: "telegram")

      expect(doc).not_to be_persisted
      expect(doc.errors[:base]).to include(SupportingDocument::BAD_INTAKE_CHANNEL)
    end
  end

  describe "Criterion 2: authorized XML fiscal fields remain untouched" do
    it "persists context_caption alongside locked uploaded_xml fiscal fields" do
      xml_file = authorized_xml("proc-nfe.xml", emit: "Cartório Central", vnf: "240.50", dhemi: "2026-05-14T10:00:00-03:00", chave: nfe_chave)
      doc = SupportingDocument.insert(
        organization: organization,
        account: account,
        kind: "nota_fiscal",
        amount: "999,00",
        date: "2026-05-01",
        payee: "Outro Nome",
        context_caption: "Notas leo cartório",
        xml: xml_file
      )

      expect(doc).to be_persisted
      expect(doc.context_caption).to eq("Notas leo cartório")
      expect(doc.intake_channel).to eq("web")
      expect(doc.fields_origin).to eq("uploaded_xml")
      expect(doc.fields_locked?).to eq(true)
      expect(doc.amount_cents).to eq(24050)
      expect(doc.document_on).to eq(Date.new(2026, 5, 14))
      expect(doc.payee).to eq("Cartório Central")
    end
  end

  describe "Criterion 4: editing web context_caption and closed-month guard" do
    it "updates context_caption on a web document without changing observation or locked XML fields" do
      xml_file = authorized_xml("proc-nfe.xml", emit: "Cartório Central", vnf: "240.50", dhemi: "2026-05-14T10:00:00-03:00", chave: nfe_chave)
      doc = SupportingDocument.insert(
        organization: organization,
        account: account,
        kind: "nota_fiscal",
        amount: "240,50",
        date: "2026-05-14",
        payee: "Cartório Central",
        observation: "Nota original",
        context_caption: "Legenda inicial",
        xml: xml_file
      )

      doc.apply(context_caption: "  Nova legenda atualizada  ")

      expect(doc.errors).to be_empty
      doc.reload
      expect(doc.context_caption).to eq("Nova legenda atualizada")
      expect(doc.observation).to eq("Nota original")
      expect(doc.amount_cents).to eq(24050)
      expect(doc.payee).to eq("Cartório Central")
      expect(doc.fields_origin).to eq("uploaded_xml")
    end

    it "rejects updating context_caption when document belongs to a closed month" do
      month, _statement = plant_month(organization)
      doc = insert_doc(context_caption: "Legenda antiga")
      doc.update!(month: month)
      month.update!(closed: true)

      doc.apply(context_caption: "Tentativa em mês fechado")

      expect(doc.errors[:base]).to include(Month::CLOSED)
      expect(doc.reload.context_caption).to eq("Legenda antiga")
    end
  end

  describe "Criterion 5: external intake_channel locks context_caption" do
    it "locks context_caption for whatsapp documents while allowing observation updates" do
      doc = insert_doc(
        context_caption: "Sinal pagamento César 27/08",
        intake_channel: SupportingDocument::CHANNEL_WHATSAPP
      )

      expect(doc).to be_persisted
      expect(doc.intake_channel).to eq("whatsapp")
      expect(doc.context_caption_locked?).to eq(true)
      expect(doc.context_caption_edit_label).to eq("Legenda original (WhatsApp)")

      doc.apply(context_caption: "Tentativa de alterar")
      expect(doc.errors[:base]).to include("A legenda original enviada por outro canal não pode ser alterada")
      expect(doc.reload.context_caption).to eq("Sinal pagamento César 27/08")

      doc.apply(context_caption: "")
      expect(doc.errors[:base]).to include("A legenda original enviada por outro canal não pode ser alterada")
      expect(doc.reload.context_caption).to eq("Sinal pagamento César 27/08")

      doc.apply(observation: "Observação do coordenador")
      expect(doc.errors).to be_empty
      expect(doc.reload.observation).to eq("Observação do coordenador")
      expect(doc.context_caption).to eq("Sinal pagamento César 27/08")
      expect(doc.intake_channel).to eq("whatsapp")
    end
  end

  describe "Criterion 6: confirm_identified_sefaz preserves context_caption and intake_channel" do
    it "preserves context_caption and intake_channel on SEFAZ XML confirmation" do
      install_a1
      doc = SupportingDocument.insert(
        organization: organization,
        account: account,
        kind: "nota_fiscal",
        amount: "100,00",
        date: "2026-05-10",
        payee: "Rascunho",
        context_caption: "Sinal pagamento César 27/08",
        intake_channel: SupportingDocument::CHANNEL_WHATSAPP,
        photo: photo_jpg
      )
      doc.update!(chave: nfe_chave, sefaz_confirm_pending: true)
      SefazConsulta.current.set(
        nfe_chave,
        SefazConsulta::Xml.new(authorized_nfe_xml(emit: "Fornecedor SEFAZ", vnf: "180.00", dhemi: "2026-05-12T10:00:00-03:00", chave: nfe_chave))
      )

      expect(doc.confirm_identified_sefaz).to eq(true)
      doc.reload
      expect(doc.fields_origin).to eq("identified")
      expect(doc.payee).to eq("Fornecedor SEFAZ")
      expect(doc.amount_cents).to eq(18000)
      expect(doc.context_caption).to eq("Sinal pagamento César 27/08")
      expect(doc.intake_channel).to eq("whatsapp")
    end

    it "preserves context_caption and intake_channel on SEFAZ Resumo confirmation" do
      install_a1
      doc = SupportingDocument.insert(
        organization: organization,
        account: account,
        kind: "nota_fiscal",
        amount: "100,00",
        date: "2026-05-10",
        payee: "Rascunho",
        context_caption: "Pgto Cesar 3 notas",
        intake_channel: SupportingDocument::CHANNEL_WEB,
        photo: photo_jpg
      )
      doc.update!(chave: nfe_chave, sefaz_confirm_pending: true)
      SefazConsulta.current.set(
        nfe_chave,
        SefazConsulta::Resumo.new(amount_cents: 19500, payee: "Fornecedor Resumo", document_on: Date.new(2026, 5, 13))
      )

      expect(doc.confirm_identified_sefaz).to eq(true)
      doc.reload
      expect(doc.fields_origin).to eq("identified")
      expect(doc.payee).to eq("Fornecedor Resumo")
      expect(doc.amount_cents).to eq(19500)
      expect(doc.context_caption).to eq("Pgto Cesar 3 notas")
      expect(doc.intake_channel).to eq("web")
    end
  end

  describe "Criterion 7: SummarySpreadsheet keeps reading observation only" do
    it "outputs observation and ignores context_caption in Documentos sem casamento" do
      month, _statement = plant_month(organization)
      doc = insert_doc(
        payee: "Papelaria Central",
        observation: "pago em dinheiro",
        context_caption: "Pgto Cesar 3 notas"
      )
      doc.update!(month: month)

      parsed = RubyXL::Parser.parse_buffer(SummarySpreadsheet.bytes(month))
      values = sheet_cell_values(parsed)
      unmatched_header_idx = values.index { |row| row.first == "Arquivo" && row.include?("Favorecido") }
      unmatched_row = values[unmatched_header_idx + 1]

      expect(unmatched_row[4]).to eq("Papelaria Central")
      expect(unmatched_row[5]).to eq("pago em dinheiro")
      expect(sheet_text(parsed)).not_to include("Pgto Cesar 3 notas")
    end

    it "leaves Observação blank when only context_caption is present" do
      month, _statement = plant_month(organization)
      doc = insert_doc(
        payee: "Papelaria Central",
        observation: nil,
        context_caption: "Pgto Cesar 3 notas"
      )
      doc.update!(month: month)

      parsed = RubyXL::Parser.parse_buffer(SummarySpreadsheet.bytes(month))
      values = sheet_cell_values(parsed)
      unmatched_header_idx = values.index { |row| row.first == "Arquivo" && row.include?("Favorecido") }
      unmatched_row = values[unmatched_header_idx + 1]

      expect(unmatched_row[5]).to eq("")
      expect(sheet_text(parsed)).not_to include("Pgto Cesar 3 notas")
    end
  end

  describe "Criterion 8: insert_batch batch_caption fallback and per-item override" do
    it "applies batch_caption to items without context_caption and respects per-item override" do
      inserted, failure = SupportingDocument.insert_batch(
        organization: organization,
        account: account,
        batch_caption: "  Pgto Cesar 3 notas  ",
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
            context_caption: "  Cupom combustível  ",
            file: photo_named("nota2.jpg")
          }
        ]
      )

      expect(failure).to be_nil
      expect(inserted.size).to eq(2)
      expect(inserted[0].context_caption).to eq("Pgto Cesar 3 notas")
      expect(inserted[0].intake_channel).to eq("web")
      expect(inserted[1].context_caption).to eq("Cupom combustível")
      expect(inserted[1].intake_channel).to eq("web")
    end

    it "rejects batch_caption over 500 characters and persists zero documents" do
      inserted, failure = SupportingDocument.insert_batch(
        organization: organization,
        account: account,
        batch_caption: "b" * (SupportingDocument::CONTEXT_CAPTION_MAX + 1),
        documents: [
          {
            kind: "recibo",
            amount: "100,00",
            date: "2026-05-10",
            payee: "Padaria Central",
            file: photo_named("nota1.jpg")
          }
        ]
      )

      expect(inserted).to eq([])
      expect(failure).to eq(SupportingDocument::CONTEXT_CAPTION_LENGTH)
      expect(SupportingDocument.count).to eq(0)
    end
  end
end
