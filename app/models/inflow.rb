class Inflow < ApplicationRecord
  belongs_to :bank_statement

  def self.without_catalog(records)
    Array(records).reject { |inflow| InvestmentTransferCatalog.inflow?(inflow) }
  end
end
