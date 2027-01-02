require "securerandom"

module RecordHelpers
  def create_organization!(name:, principal_coordinator_account: nil, **attrs)
    principal_coordinator_account ||= Account.create!(email: "principal-#{SecureRandom.hex(8)}@exemplo.org")
    Organization.create!(name: name, principal_coordinator_account: principal_coordinator_account, **attrs)
  end

  def plant_coordinator(email: "coord@example.com", organization_name: "ONG Norte", google_uid: "uid-#{email}")
    account = Account.create!(email: email, google_uid: google_uid)
    organization = Organization.create!(name: organization_name, principal_coordinator_account: account)
    Access.create!(account: account, organization: organization, kind: :coordinator)
    [ account, organization ]
  end

  def plant_submitter(email: "submitter@example.com", organization: nil, organization_name: "ONG Norte", google_uid: "uid-#{email}")
    organization ||= create_organization!(name: organization_name)
    account = Account.create!(email: email, google_uid: google_uid)
    Access.create!(account: account, organization: organization, kind: :submitter)
    [ account, organization ]
  end

  def truncate_product_tables
    ActiveStorage::VariantRecord.delete_all
    ActiveStorage::Attachment.delete_all
    ActiveStorage::Blob.delete_all
    Payment.delete_all
    Inflow.delete_all
    BankStatement.delete_all
    AuxiliaryStatement.delete_all
    SupportingDocument.delete_all
    Justification.delete_all
    Match.delete_all
    AssistedSuggestion.delete_all
    MonthAnalysis.delete_all
    Month.delete_all
    ExtraExceptionKind.delete_all
    BankAccount.delete_all
    Invite.delete_all
    Access.delete_all
    Organization.delete_all
    Account.delete_all
  end
end
