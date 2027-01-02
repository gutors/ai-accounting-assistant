require "rails_helper"

RSpec.describe AuxiliaryStatement, type: :model do
  include ActiveJob::TestHelper
  def organization
    @organization ||= create_organization!(name: "ONG Norte")
  end

  def open_month(year_month: "2026-05")
    Month.open(organization: organization, year_month: year_month)
  end

  def bb_account(name: "Banco do Brasil")
    BankAccount.create_for(organization: organization, name: name, compe: "001")
  end

  def pdf_upload(name: "rende-facil.pdf", bytes: "pdf-bytes")
    upload_path(name, bytes, "application/pdf")
  end

  describe ".package_slug_for" do
    it "prefixes the bank account slug when the label slug does not start with it" do
      account = bb_account(name: "Banco do Brasil")

      expect(described_class.package_slug_for(label: "Rende Fácil", bank_account: account))
        .to eq("banco-do-brasil-rende-facil")
    end

    it "does not duplicate the bank account slug prefix when the label starts with it" do
      account = bb_account(name: "Banco do Brasil")

      expect(described_class.package_slug_for(label: "Banco do Brasil Rende Fácil", bank_account: account))
        .to eq("banco-do-brasil-rende-facil")
    end

    it "uses only the label slug when unlinked" do
      expect(described_class.package_slug_for(label: "Rendimento Poupança", bank_account: nil))
        .to eq("rendimento-poupanca")
    end
  end

  describe ".attach" do
    it "persists a linked PDF without creating Inflow or Payment rows" do
      month = open_month
      account = bb_account(name: "Conta Principal")

      auxiliary = described_class.attach(
        month: month,
        label: "  BB Rende Fácil  ",
        bank_account: account,
        pdf: statement_pdf
      )

      expect(auxiliary).to be_persisted
      expect(auxiliary.errors).to be_empty
      expect(auxiliary.label).to eq("BB Rende Fácil")
      expect(auxiliary.slug).to eq("bb-rende-facil")
      expect(auxiliary.package_slug).to eq("conta-principal-bb-rende-facil")
      expect(auxiliary.package_path).to eq("extratos/extrato-conta-principal-bb-rende-facil.pdf")
      expect(auxiliary.pdf).to be_attached
      expect(Inflow.count).to eq(0)
      expect(Payment.count).to eq(0)
    end

    it "persists an unlinked PDF for Geral do mês" do
      month = open_month

      auxiliary = described_class.attach(
        month: month,
        label: "Rendimento Poupança",
        bank_account: nil,
        pdf: statement_pdf
      )

      expect(auxiliary).to be_persisted
      expect(auxiliary.bank_account).to be_nil
      expect(auxiliary.package_slug).to eq("rendimento-poupanca")
    end

    it "rejects missing PDF" do
      month = open_month

      auxiliary = described_class.attach(month: month, label: "BB Rende Fácil", pdf: nil)

      expect(auxiliary).not_to be_persisted
      expect(auxiliary.errors[:base]).to include("Envie o arquivo PDF")
    end

    it "rejects CSV, XLSX, and JPEG uploads" do
      month = open_month
      jpeg = upload_path("foto.jpg", "jpeg-bytes", "image/jpeg")

      [ bb_csv, bb_xlsx, jpeg ].each do |non_pdf|
        auxiliary = described_class.attach(month: month, label: "BB Rende Fácil", pdf: non_pdf)

        expect(auxiliary).not_to be_persisted
        expect(auxiliary.errors[:base]).to include("O extrato auxiliar deve ser um arquivo PDF")
      end
    end

    it "accepts exact 10 MB PDF and rejects 10_485_761 bytes" do
      month = open_month
      exact = pdf_upload(name: "exact.pdf", bytes: "a" * 10_485_760)
      too_big = oversized_pdf

      ok = described_class.attach(month: month, label: "Limite Exato", pdf: exact)
      expect(ok).to be_persisted

      rejected = described_class.attach(month: month, label: "Acima do Limite", pdf: too_big)
      expect(rejected).not_to be_persisted
      expect(rejected.errors[:base]).to include("Cada arquivo pode ter no máximo 10 MB")
    end

    it "rejects blank label, label over 100 chars, and unslugifiable label" do
      month = open_month

      blank = described_class.attach(month: month, label: "   ", pdf: statement_pdf)
      expect(blank).not_to be_persisted
      expect(blank.errors[:base]).to include("Informe o nome do extrato auxiliar")

      too_long = described_class.attach(month: month, label: "A" * 101, pdf: statement_pdf)
      expect(too_long).not_to be_persisted
      expect(too_long.errors[:base]).to include("O nome do extrato auxiliar pode ter no máximo 100 caracteres")

      at_limit = described_class.attach(month: month, label: "A" * 100, pdf: statement_pdf)
      expect(at_limit).to be_persisted

      punct = described_class.attach(month: month, label: "---", pdf: statement_pdf)
      expect(punct).not_to be_persisted
      expect(punct.errors[:base]).to include("Informe um nome válido para o extrato auxiliar")
    end

    it "rejects duplicate package_slug in the same month but allows it in another month" do
      may = open_month(year_month: "2026-05")
      june = open_month(year_month: "2026-06")

      first = described_class.attach(month: may, label: "BB Rende Fácil", pdf: statement_pdf)
      expect(first).to be_persisted

      duplicate = described_class.attach(month: may, label: "bb rende facil", pdf: statement_pdf)
      expect(duplicate).not_to be_persisted
      expect(duplicate.errors[:base]).to include(described_class::DUPLICATE_SLUG)

      next_month = described_class.attach(month: june, label: "BB Rende Fácil", pdf: statement_pdf)
      expect(next_month).to be_persisted
    end

    it "rejects a bank account belonging to another organization" do
      month = open_month
      other_org = create_organization!(name: "Outra ONG")
      foreign_account = BankAccount.create_for(organization: other_org, name: "Alheia", compe: "001")

      auxiliary = described_class.attach(
        month: month,
        label: "BB Rende Fácil",
        bank_account: foreign_account,
        pdf: statement_pdf
      )

      expect(auxiliary).not_to be_persisted
      expect(auxiliary.errors[:base]).to include(described_class::FOREIGN_ACCOUNT)
    end

    it "rejects attaching on a closed month" do
      month = open_month
      month.update!(closed: true)

      auxiliary = described_class.attach(month: month, label: "BB Rende Fácil", pdf: statement_pdf)

      expect(auxiliary).not_to be_persisted
      expect(auxiliary.errors[:base]).to include("Mês fechado")
    end
  end

  describe "#replace" do
    it "replaces the PDF and updates label and package_slug on an open month" do
      month = open_month
      account = bb_account(name: "Conta Principal")
      auxiliary = described_class.attach(
        month: month,
        label: "BB Rende Fácil",
        bank_account: account,
        pdf: pdf_upload(name: "v1.pdf", bytes: "first-pdf")
      )

      auxiliary.replace(
        pdf: pdf_upload(name: "v2.pdf", bytes: "second-pdf"),
        label: "Fundo Reserva",
        bank_account: nil
      )

      expect(auxiliary.errors).to be_empty
      expect(auxiliary.reload.label).to eq("Fundo Reserva")
      expect(auxiliary.bank_account).to be_nil
      expect(auxiliary.package_slug).to eq("fundo-reserva")
      expect(auxiliary.pdf.filename.to_s).to eq("v2.pdf")
      expect(auxiliary.pdf.download).to eq("second-pdf")
    end

    it "keeps the previous PDF intact when replacing with an invalid file or on a closed month" do
      month = open_month
      auxiliary = described_class.attach(
        month: month,
        label: "BB Rende Fácil",
        pdf: pdf_upload(name: "v1.pdf", bytes: "first-pdf")
      )

      auxiliary.replace(pdf: bb_csv)
      expect(auxiliary.errors[:base]).to include("O extrato auxiliar deve ser um arquivo PDF")
      expect(auxiliary.reload.pdf.filename.to_s).to eq("v1.pdf")
      expect(auxiliary.pdf.download).to eq("first-pdf")

      month.update!(closed: true)
      auxiliary.reload.replace(pdf: pdf_upload(name: "v2.pdf", bytes: "second-pdf"))
      expect(auxiliary.errors[:base]).to include("Mês fechado")
      expect(auxiliary.reload.pdf.filename.to_s).to eq("v1.pdf")
      expect(auxiliary.pdf.download).to eq("first-pdf")
    end
  end

  describe "#remove_from_month" do
    it "purges the PDF and destroys the record on an open month" do
      month = open_month
      auxiliary = described_class.attach(month: month, label: "BB Rende Fácil", pdf: statement_pdf)
      blob_id = auxiliary.pdf.blob.id

      perform_enqueued_jobs do
        auxiliary.remove_from_month
      end

      expect(auxiliary.errors).to be_empty
      expect(described_class.exists?(auxiliary.id)).to be(false)
      expect(ActiveStorage::Blob.exists?(blob_id)).to be(false)
    end

    it "refuses removal on a closed month and keeps record and PDF intact" do
      month = open_month
      auxiliary = described_class.attach(month: month, label: "BB Rende Fácil", pdf: statement_pdf)
      month.update!(closed: true)

      auxiliary.reload.remove_from_month

      expect(auxiliary.errors[:base]).to include("Mês fechado")
      expect(described_class.exists?(auxiliary.id)).to be(true)
      expect(auxiliary.reload.pdf).to be_attached
    end
  end

  describe "Month#discard_never_sent" do
    it "destroys attached auxiliary statements and the month without FK errors" do
      month = open_month
      auxiliary = described_class.attach(month: month, label: "BB Rende Fácil", pdf: statement_pdf)
      blob_id = auxiliary.pdf.blob.id

      perform_enqueued_jobs do
        month.discard_never_sent
      end

      expect(month.errors).to be_empty
      expect(Month.exists?(month.id)).to be(false)
      expect(described_class.exists?(auxiliary.id)).to be(false)
      expect(ActiveStorage::Blob.exists?(blob_id)).to be(false)
    end
  end

  describe "SummarySpreadsheet" do
    it "includes 0 rows from auxiliary statements in Recebimentos and Custos/Despesas" do
      month, _statement = plant_month(organization)
      described_class.attach(month: month, label: "BB Rende Fácil", pdf: statement_pdf)

      workbook = RubyXL::Parser.parse_buffer(SummarySpreadsheet.bytes(month))
      values = sheet_cell_values(workbook)
      recebimentos_header = values.index { |row| row.first == "Data" && row.include?("Detalhe") }
      receita_total_row = values.index { |row| row.first == "Receita total" }

      expect(receita_total_row - recebimentos_header - 1).to eq(0)
      expect(custos_data_rows(values)).to be_empty
      expect(sheet_text(workbook)).not_to include("BB Rende Fácil")
    end
  end

  describe ".slots_for" do
    it "merges expected labels from active accounts with attached statements on open months without duplicates" do
      month = open_month
      active = BankAccount.create_for(
        organization: organization,
        name: "Banco do Brasil",
        compe: "001",
        expected_auxiliary_statements: [ "BB Rende Fácil", "Fundo Reserva" ]
      )
      inactive = BankAccount.create_for(
        organization: organization,
        name: "Conta Inativa",
        compe: "290",
        expected_auxiliary_statements: [ "Extrato Antigo" ]
      )
      inactive.apply_from(active: false)

      attached = described_class.attach(
        month: month,
        label: "BB Rende Fácil",
        bank_account: active,
        pdf: statement_pdf
      )

      slots = described_class.slots_for(month, organization.bank_accounts.where(active: true).order(:name))

      expect(slots.map { |slot| [ slot.label, slot.status ] }).to eq([
        [ "Fundo Reserva", :expected ],
        [ "BB Rende Fácil", :attached ]
      ])
      expect(slots.last.auxiliary_statement).to eq(attached)
    end

    it "omits unattached expected slots on a closed month" do
      month = open_month
      active = BankAccount.create_for(
        organization: organization,
        name: "Banco do Brasil",
        compe: "001",
        expected_auxiliary_statements: [ "BB Rende Fácil", "Fundo Reserva" ]
      )
      described_class.attach(month: month, label: "Fundo Reserva", bank_account: active, pdf: statement_pdf)
      month.update!(closed: true)

      slots = described_class.slots_for(month, [ active ])

      expect(slots.map { |slot| [ slot.label, slot.status ] }).to eq([ [ "Fundo Reserva", :attached ] ])
    end

    it "does not duplicate an attached expected slot after its bank account is renamed" do
      month = open_month
      account = BankAccount.create_for(
        organization: organization,
        name: "Banco do Brasil",
        compe: "001",
        expected_auxiliary_statements: [ "BB Rende Fácil" ]
      )
      attached = described_class.attach(
        month: month,
        label: "BB Rende Fácil",
        bank_account: account,
        pdf: statement_pdf
      )
      expect(account.apply_from(name: "Conta Corrente BB")).to be(true)

      slots = described_class.slots_for(month, [ account.reload ])

      expect(slots.map { |slot| [ slot.label, slot.status ] }).to eq([ [ "BB Rende Fácil", :attached ] ])
      expect(slots.first.auxiliary_statement).to eq(attached)
    end
  end
end
