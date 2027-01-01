require "rails_helper"

RSpec.describe BankStatement, type: :model do
  def organization
    @organization ||= create_organization!(name: "ONG")
  end

  def month
    @month ||= Month.open(organization: organization, year_month: "2026-05")
  end

  def bb_account
    @bb_account ||= BankAccount.create_for(organization: organization, name: "Conta Principal", compe: "001")
  end

  def pagseguro_account
    @pagseguro_account ||= BankAccount.create_for(organization: organization, name: "PagSeguro", compe: "290")
  end

  it "has_one_attached pdf and spreadsheet" do
    expect(BankStatement.reflect_on_attachment(:pdf)).to be_present
    expect(BankStatement.reflect_on_attachment(:spreadsheet)).to be_present
  end

  it "import BB xlsx persists one BankStatement for the month and account" do
    statement = BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: bb_xlsx)

    expect(statement).to be_persisted
    expect(statement.month).to eq(month)
    expect(statement.bank_account).to eq(bb_account)
    expect(BankStatement.where(month: month, bank_account: bb_account).count).to eq(1)
  end

  it "BB May 2026 fixture yields 13 Inflows and 8 Payments omitting Rende Facil" do
    statement = BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: bb_xlsx)

    expect(statement.inflows.count).to eq(13)
    expect(statement.payments.count).to eq(8)
    expect(statement.inflows.where("history ILIKE ?", "%rende%")).to be_empty
    expect(statement.payments.where("history ILIKE ?", "%rende%")).to be_empty
  end

  it "BB fixture tarifa is Payment 15500 cents on 2026-05-11" do
    statement = BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: bb_xlsx)
    payment = statement.payments.find_by!(amount_cents: 15500)

    expect(payment.occurred_on).to eq(Date.new(2026, 5, 11))
    expect(payment.history).to include("Tarifa Pacote de Serviços")
  end

  it "BB fixture Pix Recebido is Inflow 6300 cents with detalhamento" do
    statement = BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: bb_xlsx)
    inflow = statement.inflows.find_by!(amount_cents: 6300, occurred_on: Date.new(2026, 5, 4))

    expect(inflow.history).to eq("Pix - Recebido — 04/05 17:51 DIEGO OLIVEIRA VIEIRA")
  end

  it "BB fixture skips Saldo Anterior and S A L D O" do
    statement = BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: bb_xlsx)
    expect(statement).to be_persisted

    histories = statement.inflows.pluck(:history) + statement.payments.pluck(:history)
    expect(histories).not_to be_empty
    expect(histories).not_to include("Saldo Anterior")
    expect(histories).not_to include("S A L D O")
    expect(histories.none? { |history| history.strip == "Saldo Anterior" || history.strip == "S A L D O" }).to be(true)
  end

  it "tarifa amount_cents is Integer 15500" do
    statement = BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: bb_xlsx)
    payment = statement.payments.find_by!(amount_cents: 15500)

    expect(payment.amount_cents).to be_a(Integer)
    expect(payment.amount_cents).to eq(15500)
  end

  it "import attaches pdf and spreadsheet via Active Storage" do
    statement = BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: bb_xlsx)

    expect(statement.pdf).to be_attached
    expect(statement.spreadsheet).to be_attached
    expect(statement.pdf.blob.service_name).to eq("test")
    expect(statement.spreadsheet.blob.service_name).to eq("test")
    expect(Rails.root.join("config/storage.yml").read).not_to match(/Drive/)
  end

  it "rejects import without spreadsheet" do
    statement = BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: nil)

    expect(statement).not_to be_persisted
    expect(statement.errors[:base]).to include("Envie a planilha")
    expect(BankStatement.count).to eq(0)
  end

  it "import without pdf persists spreadsheet only" do
    statement = BankStatement.import(month: month, bank_account: bb_account, pdf: nil, spreadsheet: bb_xlsx)

    expect(statement).to be_persisted
    expect(statement.spreadsheet).to be_attached
    expect(statement.spreadsheet.filename.to_s).to eq("extrato-maio-2026.xlsx")
    expect(statement.pdf).not_to be_attached
  end

  it "rejects BB xlsx whose headers are not the eleven names" do
    statement = BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: scrambled_xlsx)

    expect(statement).not_to be_persisted
    expect(BankStatement.count).to eq(0)
  end

  it "import BB csv yields 13 Inflows and 8 Payments omitting Rende Facil" do
    statement = BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: bb_csv)

    expect(statement.inflows.count).to eq(13)
    expect(statement.payments.count).to eq(8)
    expect(statement.inflows.where("history ILIKE ?", "%rende%")).to be_empty
    expect(statement.payments.where("history ILIKE ?", "%rende%")).to be_empty
  end

  it "PagSeguro May 2026 fixture yields 64 Inflows and 7 Payments" do
    statement = BankStatement.import(month: month, bank_account: pagseguro_account, pdf: pagseguro_pdf, spreadsheet: pagseguro_xlsx)

    expect(statement.inflows.count).to eq(64)
    expect(statement.payments.count).to eq(7)
  end

  it "PagSeguro fixture skips Saldo do dia" do
    statement = BankStatement.import(month: month, bank_account: pagseguro_account, pdf: pagseguro_pdf, spreadsheet: pagseguro_xlsx)
    histories = statement.inflows.pluck(:history) + statement.payments.pluck(:history)

    expect(histories.none? { |history| history.start_with?("Saldo do dia") }).to be(true)
  end

  it "PagSeguro Pix enviado is Payment 151240 cents on 2026-05-11" do
    statement = BankStatement.import(month: month, bank_account: pagseguro_account, pdf: pagseguro_pdf, spreadsheet: pagseguro_xlsx)
    payment = statement.payments.find_by!(amount_cents: 151240)

    expect(payment.occurred_on).to eq(Date.new(2026, 5, 11))
    expect(payment.history).to eq("Pix enviado — VITOR CASTRO FERREIRA")
  end

  it "PagSeguro rendimento is Inflow 2 cents on 2026-05-01" do
    statement = BankStatement.import(month: month, bank_account: pagseguro_account, pdf: pagseguro_pdf, spreadsheet: pagseguro_xlsx)
    inflow = statement.inflows.find_by!(amount_cents: 2, occurred_on: Date.new(2026, 5, 1))

    expect(inflow.history).to eq("Rendimento da conta — Rendimento líquido sobre dinheiro em conta")
  end

  it "PagSeguro Entradas 0 and Saidas 1512,40 persists one Payment 151240 cents" do
    spreadsheet = pagseguro_movements_xlsx(
      [ { entradas: "0", saidas: "1512,40" } ],
      filename: "pagseguro-zero-string.xlsx"
    )
    statement = BankStatement.import(month: month, bank_account: pagseguro_account, pdf: pagseguro_pdf, spreadsheet: spreadsheet)

    expect(statement.payments.count).to eq(1)
    expect(statement.inflows.count).to eq(0)
    payment = statement.payments.first
    expect(payment.amount_cents).to eq(151240)
    expect(payment.occurred_on).to eq(Date.new(2026, 5, 11))
  end

  it "PagSeguro Entradas 0,00 and Saidas 1512,40 persists one Payment 151240 cents" do
    spreadsheet = pagseguro_movements_xlsx(
      [ { entradas: "0,00", saidas: "1512,40" } ],
      filename: "pagseguro-zero-comma.xlsx"
    )
    statement = BankStatement.import(month: month, bank_account: pagseguro_account, pdf: pagseguro_pdf, spreadsheet: spreadsheet)

    expect(statement.payments.count).to eq(1)
    expect(statement.inflows.count).to eq(0)
    expect(statement.payments.first.amount_cents).to eq(151240)
  end

  it "PagSeguro Excel numeric 0 Entradas and Saidas 1512.4 persists one Payment 151240 cents" do
    spreadsheet = pagseguro_movements_xlsx(
      [ { entradas: 0, saidas: 1512.4 } ],
      filename: "pagseguro-excel-zero.xlsx"
    )
    statement = BankStatement.import(month: month, bank_account: pagseguro_account, pdf: pagseguro_pdf, spreadsheet: spreadsheet)

    expect(statement.payments.count).to eq(1)
    expect(statement.inflows.count).to eq(0)
    expect(statement.payments.first.amount_cents).to eq(151240)
  end

  it "PagSeguro only Entradas 155,00 persists one Inflow 15500 cents" do
    spreadsheet = pagseguro_movements_xlsx(
      [ { entradas: "155,00", tipo: "Pix recebido", descricao: "Padaria Central" } ],
      filename: "pagseguro-only-entradas.xlsx"
    )
    statement = BankStatement.import(month: month, bank_account: pagseguro_account, pdf: pagseguro_pdf, spreadsheet: spreadsheet)

    expect(statement.inflows.count).to eq(1)
    expect(statement.payments.count).to eq(0)
    expect(statement.inflows.first.amount_cents).to eq(15500)
  end

  it "PagSeguro Entradas 0 and Saidas 0 persists zero movements" do
    spreadsheet = pagseguro_movements_xlsx(
      [ { entradas: "0", saidas: "0" } ],
      filename: "pagseguro-both-zero.xlsx"
    )
    statement = BankStatement.import(month: month, bank_account: pagseguro_account, pdf: pagseguro_pdf, spreadsheet: spreadsheet)

    expect(statement).to be_persisted
    expect(statement.inflows.count).to eq(0)
    expect(statement.payments.count).to eq(0)
  end

  it "PagSeguro both columns greater than zero prefers Entradas Inflow 15500 cents" do
    spreadsheet = pagseguro_movements_xlsx(
      [ { entradas: "155,00", saidas: "1512,40" } ],
      filename: "pagseguro-both-valued.xlsx"
    )
    statement = BankStatement.import(month: month, bank_account: pagseguro_account, pdf: pagseguro_pdf, spreadsheet: spreadsheet)

    expect(statement.inflows.count).to eq(1)
    expect(statement.payments.count).to eq(0)
    expect(statement.inflows.first.amount_cents).to eq(15500)
  end

  it "COMPE 290 import does not persist amount_cents 0" do
    zeros = pagseguro_movements_xlsx(
      [
        { entradas: "0", tipo: "Pix recebido", descricao: "zero string" },
        { entradas: "0,00", tipo: "Pix recebido", descricao: "zero comma" },
        { entradas: 0, tipo: "Pix recebido", descricao: "excel zero" },
        { saidas: "0", descricao: "saidas zero" },
        { entradas: "0", saidas: "0", descricao: "both zero" },
        { entradas: "0", saidas: "1512,40", descricao: "zero entradas valued saidas" }
      ],
      filename: "pagseguro-zero-encodings.xlsx"
    )
    zeros_statement = BankStatement.import(month: month, bank_account: pagseguro_account, pdf: pagseguro_pdf, spreadsheet: zeros)
    expect(zeros_statement.inflows.where(amount_cents: 0)).to be_empty
    expect(zeros_statement.payments.where(amount_cents: 0)).to be_empty

    fixture_statement = BankStatement.import(month: month, bank_account: pagseguro_account, pdf: pagseguro_pdf, spreadsheet: pagseguro_xlsx)
    expect(fixture_statement.inflows.where(amount_cents: 0)).to be_empty
    expect(fixture_statement.payments.where(amount_cents: 0)).to be_empty
  end

  it "replace keeps one BankStatement and only new movements" do
    BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: bb_xlsx)
    statement = BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: one_row_csv)

    expect(BankStatement.where(month: month, bank_account: bb_account).count).to eq(1)
    expect(statement.payments.count).to eq(1)
    expect(statement.inflows.count).to eq(0)
    expect(Payment.where("history LIKE ?", "%Tarifa Pacote de Serviços%")).to be_empty
    expect(statement.payments.first.history).to include("substituicao")
  end

  it "rejects COMPE 341" do
    itau = BankAccount.create_for(organization: organization, name: "Itaú", compe: "341")
    statement = BankStatement.import(month: month, bank_account: itau, pdf: statement_pdf, spreadsheet: bb_xlsx)

    expect(statement).not_to be_persisted
    expect(BankStatement.count).to eq(0)
  end

  it "rejects import for inactive BankAccount with no statement" do
    bb_account.apply_from(active: false)
    statement = BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: bb_xlsx)

    expect(statement).not_to be_persisted
    expect(BankStatement.count).to eq(0)
  end

  it "rejects a file larger than 10485760 bytes" do
    statement = BankStatement.import(month: month, bank_account: bb_account, pdf: oversized_pdf, spreadsheet: bb_xlsx)

    expect(statement).not_to be_persisted
    expect(BankStatement.count).to eq(0)
  end

  it "rejects movement file extension ofx" do
    statement = BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: ofx_file)

    expect(statement).not_to be_persisted
    expect(statement.errors[:base]).to include("Envie a planilha")
    expect(BankStatement.count).to eq(0)
  end

  it "replace without pdf keeps the attached pdf" do
    BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: bb_xlsx)
    statement = BankStatement.import(month: month, bank_account: bb_account, pdf: nil, spreadsheet: one_row_csv)

    expect(BankStatement.where(month: month, bank_account: bb_account).count).to eq(1)
    expect(statement.pdf).to be_attached
    expect(statement.pdf.filename.to_s).to eq("extrato-maio-2026.pdf")
    expect(statement.spreadsheet.filename.to_s).to eq("replace.csv")
  end

  it "import pdf onto spreadsheet-only attaches pdf" do
    BankStatement.import(month: month, bank_account: bb_account, pdf: nil, spreadsheet: bb_xlsx)
    statement = BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: bb_xlsx)

    expect(statement.pdf).to be_attached
    expect(statement.pdf.filename.to_s).to eq("extrato-maio-2026.pdf")
    expect(statement.spreadsheet.filename.to_s).to eq("extrato-maio-2026.xlsx")
  end

  it "rejects BB movement whose date is not in 2026-05" do
    statement = BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: bb_csv_with_april_row)

    expect(statement).not_to be_persisted
    expect(BankStatement.count).to eq(0)
  end

  it "zero movements after skips still persist BankStatement" do
    statement = BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: zero_row_csv)

    expect(statement).to be_persisted
    expect(statement.inflows.count).to eq(0)
    expect(statement.payments.count).to eq(0)
  end

  describe "concurrent imports persist exactly one BankStatement" do
    self.use_transactional_tests = false

    it "concurrent imports persist exactly one BankStatement" do
      truncate_product_tables
      org = create_organization!(name: "ONG")
      opened = Month.open(organization: org, year_month: "2026-05")
      account = BankAccount.create_for(organization: org, name: "Conta Principal", compe: "001")

      run_in_parallel(2) do
        BankStatement.import(month: opened, bank_account: account, pdf: statement_pdf, spreadsheet: bb_xlsx)
      rescue ActiveRecord::RecordNotUnique
        nil
      end

      expect(BankStatement.where(month: opened, bank_account: account).count).to eq(1)
    ensure
      truncate_product_tables
    end
  end

  it "replace destroys Payments and their Match" do
    BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: bb_xlsx)
    payment = Payment.find_by!(amount_cents: 15500)
    account = Account.create!(email: "coord@example.com", google_uid: "uid-coord")
    document = plant_recibo(organization, account, payee: "Padaria Central", amount: "155,00")
    Match.confirm(month: month, payments: [ payment ], supporting_documents: [ document ])

    BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: one_row_csv)

    expect(Match.count).to eq(0)
    expect(document.reload.match_id).to be_nil
    expect(document.month_id).to be_nil
  end

  it "import while Month closed does not replace" do
    existing = BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: bb_xlsx)
    payment_count = existing.payments.count
    month.update!(closed: true)

    result = BankStatement.import(month: month, bank_account: bb_account, pdf: statement_pdf, spreadsheet: one_row_csv)

    expect(result.errors[:base]).to include("Mês fechado")
    expect(existing.reload.payments.count).to eq(payment_count)
  end

  it "persist_import on COMPE 001 skips catalog debit and inserts other movements" do
    statement = BankStatement.import(
      month: month, bank_account: bb_account, pdf: nil, spreadsheet: catalog_ordinary_and_credit_bb_csv
    )

    expect(statement.inflows.count).to eq(1)
    expect(statement.payments.count).to eq(1)
    expect(statement.payments.first.history).to include("Pix - Enviado")
    expect(statement.payments.where("history LIKE ?", "%Rende%")).to be_empty
  end

  it "persist_import on COMPE 033 inserts Rende Facil debit as Payment" do
    santander = BankAccount.create_for(organization: organization, name: "Santander", compe: "033")
    statement = BankStatement.create!(month: month, bank_account: santander)
    movement = StatementSpreadsheet::Movement.new(
      occurred_on: Date.new(2026, 5, 11),
      amount_cents: 2000,
      history: "Transferência — BB Rende Fácil",
      credit: false
    )
    statement.send(
      :persist_import,
      pdf: nil,
      spreadsheet: one_row_csv,
      movements: [ movement ]
    )

    expect(statement.payments.count).to eq(1)
    expect(statement.payments.first.history).to eq("Transferência — BB Rende Fácil")
  end

  it "persist_import on COMPE 001 skips Rende Facil credit and debit while inserting ordinary movements" do
    statement = BankStatement.create!(month: month, bank_account: bb_account)
    movements = [
      StatementSpreadsheet::Movement.new(
        occurred_on: Date.new(2026, 5, 4),
        amount_cents: 1000,
        history: "Pix - Recebido — entrada",
        credit: true
      ),
      StatementSpreadsheet::Movement.new(
        occurred_on: Date.new(2026, 5, 6),
        amount_cents: 61000,
        history: "BB Rende Fácil — Rende Facil",
        credit: true
      ),
      StatementSpreadsheet::Movement.new(
        occurred_on: Date.new(2026, 5, 11),
        amount_cents: 2000,
        history: "Transferência — BB Rende Fácil",
        credit: false
      ),
      StatementSpreadsheet::Movement.new(
        occurred_on: Date.new(2026, 5, 20),
        amount_cents: 3000,
        history: "Pix - Enviado — saida",
        credit: false
      )
    ]
    statement.send(
      :persist_import,
      pdf: nil,
      spreadsheet: one_row_csv,
      movements: movements
    )

    expect(statement.inflows.count).to eq(1)
    expect(statement.inflows.first.history).to eq("Pix - Recebido — entrada")
    expect(statement.payments.count).to eq(1)
    expect(statement.payments.first.history).to eq("Pix - Enviado — saida")
    expect(statement.inflows.where("history ILIKE ?", "%rende%")).to be_empty
    expect(statement.payments.where("history ILIKE ?", "%rende%")).to be_empty
  end

  it "persist_import on COMPE 033 inserts Rende Facil credit as Inflow" do
    santander = BankAccount.create_for(organization: organization, name: "Santander", compe: "033")
    statement = BankStatement.create!(month: month, bank_account: santander)
    movement = StatementSpreadsheet::Movement.new(
      occurred_on: Date.new(2026, 5, 4),
      amount_cents: 1000,
      history: "Transferência — BB Rende Fácil",
      credit: true
    )
    statement.send(
      :persist_import,
      pdf: nil,
      spreadsheet: one_row_csv,
      movements: [ movement ]
    )

    expect(statement.inflows.count).to eq(1)
    expect(statement.payments.count).to eq(0)
    expect(statement.inflows.first.history).to eq("Transferência — BB Rende Fácil")
  end
end
