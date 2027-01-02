class AddExpectedAuxiliaryStatementsToBankAccounts < ActiveRecord::Migration[8.1]
  def change
    add_column :bank_accounts, :expected_auxiliary_statements, :string, array: true, default: [], null: false
  end
end
