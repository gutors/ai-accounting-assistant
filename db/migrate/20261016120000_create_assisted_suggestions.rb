class CreateAssistedSuggestions < ActiveRecord::Migration[8.1]
  def change
    create_table :assisted_suggestions do |t|
      t.references :month, null: false, foreign_key: true
      t.string :suggestion_type, null: false
      t.bigint :payment_ids, array: true, null: false, default: []
      t.bigint :supporting_document_ids, array: true, null: false, default: []
      t.string :exception_kind
      t.references :extra_exception_kind, null: true, foreign_key: { on_delete: :nullify }
      t.string :reason, null: false
      t.text :draft_observation

      t.timestamps
    end
  end
end
