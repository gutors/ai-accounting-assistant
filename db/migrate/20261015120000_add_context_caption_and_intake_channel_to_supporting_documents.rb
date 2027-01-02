class AddContextCaptionAndIntakeChannelToSupportingDocuments < ActiveRecord::Migration[8.1]
  def change
    add_column :supporting_documents, :context_caption, :text
    add_column :supporting_documents, :intake_channel, :string, default: "web", null: false
  end
end
