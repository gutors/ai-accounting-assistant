require "rails_helper"

RSpec.describe MonthAnalysisJob, type: :job do
  it "delegates to MonthAnalysis.perform_for and updates status" do
    _account, organization = plant_coordinator(email: "job@exemplo.org", organization_name: "ONG Job")
    month, statement = plant_month(organization, year_month: "2026-08")
    plant_payment(statement, 12000, history: "Pix Qualquer")
    analysis = MonthAnalysis.create!(month: month, status: "queued")

    described_class.perform_now(analysis.id)

    expect(analysis.reload.status).to eq("completed")
    expect(analysis.started_at).to be_present
    expect(analysis.finished_at).to be_present
  end
end
