class CreateMonthAnalysesAndTriage < ActiveRecord::Migration[8.1]
  def change
    create_table :month_analyses do |t|
      t.references :month, null: false, foreign_key: true, index: { unique: true }
      t.string :status, null: false, default: "queued"
      t.string :error_message
      t.datetime :started_at
      t.datetime :finished_at
      t.integer :pix_flagged_count, null: false, default: 0

      t.timestamps
    end

    add_column :assisted_suggestions, :confidence, :string, null: false, default: "attention"
    add_column :supporting_documents, :triage_status, :string, null: false, default: "document"
  end
end
