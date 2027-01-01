require "rails_helper"

RSpec.describe Inflow, type: :model do
  def organization
    @organization ||= create_organization!(name: "ONG")
  end

  def month_and_statement
    @month_and_statement ||= plant_month(organization)
  end

  def statement
    month_and_statement[1]
  end

  it "without_catalog omits COMPE 001 Rende Facil inflows and keeps ordinary and other bank inflows" do
    month = month_and_statement[0]
    bb_redemption = plant_inflow(statement, 61000, history: "BB Rende Fácil — Rende Facil")
    bb_unaccented = plant_inflow(statement, 9893, history: "RENDE FACIL")
    bb_ordinary = plant_inflow(statement, 6300, history: "Pix - Recebido — 04/05 17:51 DIEGO OLIVEIRA VIEIRA")
    santander = BankAccount.create_for(organization: organization, name: "Santander", compe: "033")
    santander_statement = BankStatement.create!(month: month, bank_account: santander)
    santander_inflow = plant_inflow(santander_statement, 1000, history: "Transferência — BB Rende Fácil")

    visible = Inflow.without_catalog(
      Inflow.joins(:bank_statement)
        .where(bank_statements: { month_id: month.id })
        .includes(bank_statement: { bank_account: :bank })
    )

    expect(visible).to include(bb_ordinary, santander_inflow)
    expect(visible).not_to include(bb_redemption, bb_unaccented)
  end
end
