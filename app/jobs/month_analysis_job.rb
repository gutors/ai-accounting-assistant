class MonthAnalysisJob < ApplicationJob
  queue_as :default

  def perform(analysis_id)
    MonthAnalysis.perform_for(analysis_id)
  end
end
