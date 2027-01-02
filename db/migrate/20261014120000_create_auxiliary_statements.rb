class CreateAuxiliaryStatements < ActiveRecord::Migration[8.1]
  def change
    create_table :auxiliary_statements do |t|
      t.references :month, null: false, foreign_key: true
      t.references :bank_account, null: true, foreign_key: true
      t.string :label, limit: 100, null: false
      t.string :slug, null: false
      t.string :package_slug, null: false

      t.timestamps
    end

    add_index :auxiliary_statements, [ :month_id, :package_slug ], unique: true
  end
end
