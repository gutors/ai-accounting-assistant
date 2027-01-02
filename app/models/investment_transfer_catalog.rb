class InvestmentTransferCatalog
  ROWS = [
    { compe: "001", substring: "rende facil" }
  ].freeze

  def self.match?(compe:, history:)
    haystack = I18n.transliterate(history.to_s).downcase
    ROWS.any? { |row| row[:compe] == compe.to_s && haystack.include?(row[:substring]) }
  end

  def self.debit?(compe:, history:)
    match?(compe: compe, history: history)
  end

  def self.credit?(compe:, history:)
    match?(compe: compe, history: history)
  end

  def self.payment?(payment)
    debit?(compe: payment.bank_statement.bank_account.bank.compe, history: payment.history)
  end

  def self.inflow?(inflow)
    credit?(compe: inflow.bank_statement.bank_account.bank.compe, history: inflow.history)
  end

  def self.movement?(compe:, movement:)
    match?(compe: compe, history: movement.history)
  end
end
