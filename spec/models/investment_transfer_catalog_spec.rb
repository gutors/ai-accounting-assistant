require "rails_helper"

RSpec.describe InvestmentTransferCatalog, type: :model do
  it "COMPE 001 debit Transferencia BB Rende Facil is a catalog match" do
    movement = StatementSpreadsheet::Movement.new(
      occurred_on: Date.new(2026, 5, 11),
      amount_cents: 2000,
      history: "Transferência — BB Rende Fácil",
      credit: false
    )

    expect(described_class.match?(compe: "001", history: movement.history)).to eq(true)
    expect(described_class.debit?(compe: "001", history: movement.history)).to eq(true)
    expect(described_class.movement?(compe: "001", movement: movement)).to eq(true)
  end

  it "COMPE 001 debit RENDE FACIL and rende facil match like Rende Facil" do
    expect(described_class.debit?(compe: "001", history: "RENDE FACIL")).to eq(true)
    expect(described_class.debit?(compe: "001", history: "rende facil")).to eq(true)
    expect(described_class.debit?(compe: "001", history: "Rende Fácil")).to eq(true)
  end

  it "COMPE 033 debit Transferencia BB Rende Facil is not a catalog match" do
    movement = StatementSpreadsheet::Movement.new(
      occurred_on: Date.new(2026, 5, 11),
      amount_cents: 2000,
      history: "Transferência — BB Rende Fácil",
      credit: false
    )

    expect(described_class.match?(compe: "033", history: movement.history)).to eq(false)
    expect(described_class.debit?(compe: "033", history: movement.history)).to eq(false)
    expect(described_class.movement?(compe: "033", movement: movement)).to eq(false)
  end

  it "COMPE 001 credit Rende Facil matches accented and unaccented histories" do
    [ "BB Rende Fácil", "RENDE FACIL", "rende facil" ].each do |history|
      movement = StatementSpreadsheet::Movement.new(
        occurred_on: Date.new(2026, 5, 6),
        amount_cents: 61000,
        history: history,
        credit: true
      )

      expect(described_class.match?(compe: "001", history: history)).to eq(true)
      expect(described_class.credit?(compe: "001", history: history)).to eq(true)
      expect(described_class.movement?(compe: "001", movement: movement)).to eq(true)
    end
  end

  it "COMPE 033 credit containing Rende Facil is not a catalog match" do
    movement = StatementSpreadsheet::Movement.new(
      occurred_on: Date.new(2026, 5, 4),
      amount_cents: 1000,
      history: "Transferência — BB Rende Fácil",
      credit: true
    )

    expect(described_class.match?(compe: "033", history: movement.history)).to eq(false)
    expect(described_class.credit?(compe: "033", history: movement.history)).to eq(false)
    expect(described_class.movement?(compe: "033", movement: movement)).to eq(false)
  end

  it "COMPE 001 ordinary credit is not a catalog match" do
    [
      "Pix - Recebido — 04/05 17:51 DIEGO OLIVEIRA VIEIRA",
      "TED-Crédito em Conta — 041 0047 ELENA MENDES DIAS",
      "Transferência recebida — 02/05 14:16 KARINA GOMES FREITAS",
      "Rendimento de conta"
    ].each do |history|
      movement = StatementSpreadsheet::Movement.new(
        occurred_on: Date.new(2026, 5, 4),
        amount_cents: 6300,
        history: history,
        credit: true
      )

      expect(described_class.match?(compe: "001", history: history)).to eq(false)
      expect(described_class.credit?(compe: "001", history: history)).to eq(false)
      expect(described_class.movement?(compe: "001", movement: movement)).to eq(false)
    end
  end
end
