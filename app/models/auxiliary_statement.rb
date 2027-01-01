class AuxiliaryStatement < ApplicationRecord
  MAX_BYTES = 10_485_760
  MAX_LABEL_LENGTH = 100
  PDF_EXT = ".pdf"
  ALLOWED_CONTENT_TYPES = %w[application/pdf application/x-pdf application/octet-stream].freeze

  MISSING_PDF = "Envie o arquivo PDF"
  INVALID_PDF = "O extrato auxiliar deve ser um arquivo PDF"
  OVERSIZE = "Cada arquivo pode ter no máximo 10 MB"
  MISSING_LABEL = "Informe o nome do extrato auxiliar"
  LABEL_TOO_LONG = "O nome do extrato auxiliar pode ter no máximo 100 caracteres"
  INVALID_LABEL = "Informe um nome válido para o extrato auxiliar"
  DUPLICATE_SLUG = "Já existe um extrato auxiliar com este nome neste mês"
  FOREIGN_ACCOUNT = "Conta bancária inválida"

  Slot = Struct.new(:auxiliary_statement, :label, :bank_account, :status, keyword_init: true) do
    def attached?
      status == :attached
    end

    def expected?
      status == :expected
    end

    def account_name
      bank_account&.name || "Geral do mês"
    end
  end

  belongs_to :month
  belongs_to :bank_account, optional: true
  has_one_attached :pdf

  validates :label, presence: true, length: { maximum: MAX_LABEL_LENGTH }
  validates :slug, presence: true
  validates :package_slug, presence: true, uniqueness: { scope: :month_id }

  def self.slug_for(label)
    ActiveSupport::Inflector.parameterize(label.to_s).presence
  end

  def self.package_slug_for(label:, bank_account: nil)
    label_slug = slug_for(label)
    return nil if label_slug.blank?
    return label_slug if bank_account.nil?

    account_slug = bank_account.slug.to_s
    if account_slug.present? && !label_slug.start_with?("#{account_slug}-")
      "#{account_slug}-#{label_slug}"
    else
      label_slug
    end
  end

  def self.slots_for(month, active_bank_accounts = [])
    persisted = month.auxiliary_statements
      .includes(:bank_account)
      .with_attached_pdf
      .order(:created_at, :id)
      .to_a

    attached_slots = persisted.map do |statement|
      Slot.new(
        auxiliary_statement: statement,
        label: statement.label,
        bank_account: statement.bank_account,
        status: :attached
      )
    end

    return attached_slots if month.closed?

    seen_slugs = persisted.map(&:package_slug).to_set
    seen_account_slugs = persisted.filter_map do |statement|
      [ statement.bank_account_id, statement.slug ] if statement.bank_account_id
    end.to_set
    expected_slots = []
    Array(active_bank_accounts).each do |account|
      Array(account.expected_auxiliary_statements).each do |expected_label|
        expected_slug = slug_for(expected_label)
        expected_package_slug = package_slug_for(label: expected_label, bank_account: account)
        next if expected_package_slug.blank?
        next if seen_slugs.include?(expected_package_slug)
        next if seen_account_slugs.include?([ account.id, expected_slug ])

        seen_slugs.add(expected_package_slug)
        seen_account_slugs.add([ account.id, expected_slug ])
        expected_slots << Slot.new(
          auxiliary_statement: nil,
          label: expected_label,
          bank_account: account,
          status: :expected
        )
      end
    end

    expected_slots + attached_slots
  end

  def self.attach(month:, label:, pdf:, bank_account: nil)
    record = new(month: month, bank_account: bank_account)
    record.submit_attach(label: label, pdf: pdf, bank_account: bank_account)
    record
  end

  def package_path
    "extratos/extrato-#{package_slug}.pdf"
  end

  def submit_attach(label:, pdf:, bank_account: nil)
    errors.clear
    if month.closed?
      errors.add(:base, Month::CLOSED)
      return self
    end

    normalized = label.to_s.strip
    return self unless validate_label(normalized)
    return self unless validate_bank_account(bank_account)
    return self unless validate_pdf(pdf, required: true)

    computed_slug = self.class.slug_for(normalized)
    computed_package_slug = self.class.package_slug_for(label: normalized, bank_account: bank_account)
    if duplicate_package_slug?(computed_package_slug)
      errors.add(:base, DUPLICATE_SLUG)
      return self
    end

    assign_attributes(
      label: normalized,
      bank_account: bank_account,
      slug: computed_slug,
      package_slug: computed_package_slug
    )

    transaction do
      save!
      self.pdf.attach(pdf)
    end
    self
  rescue ActiveRecord::RecordNotUnique
    errors.add(:base, DUPLICATE_SLUG)
    self
  end

  def replace(pdf: nil, label: :unchanged, bank_account: :unchanged)
    errors.clear
    if month.closed?
      errors.add(:base, Month::CLOSED)
      return self
    end

    candidate_label = label == :unchanged ? self.label : label.to_s.strip
    candidate_account = bank_account == :unchanged ? self.bank_account : bank_account

    return self unless validate_label(candidate_label)
    return self unless validate_bank_account(candidate_account)
    return self unless validate_pdf(pdf, required: false)

    computed_slug = self.class.slug_for(candidate_label)
    computed_package_slug = self.class.package_slug_for(label: candidate_label, bank_account: candidate_account)
    if duplicate_package_slug?(computed_package_slug, exclude_id: id)
      errors.add(:base, DUPLICATE_SLUG)
      return self
    end

    transaction do
      update!(
        label: candidate_label,
        bank_account: candidate_account,
        slug: computed_slug,
        package_slug: computed_package_slug
      )
      self.pdf.attach(pdf) if pdf.present?
    end
    self
  rescue ActiveRecord::RecordNotUnique
    errors.add(:base, DUPLICATE_SLUG)
    self
  end

  def remove_from_month
    errors.clear
    if month.closed?
      errors.add(:base, Month::CLOSED)
      return self
    end

    transaction do
      pdf.purge if pdf.attached?
      destroy!
    end
    self
  end

  private

  def validate_label(normalized)
    if normalized.blank?
      errors.add(:base, MISSING_LABEL)
      return false
    end

    if normalized.length > MAX_LABEL_LENGTH
      errors.add(:base, LABEL_TOO_LONG)
      return false
    end

    if self.class.slug_for(normalized).blank?
      errors.add(:base, INVALID_LABEL)
      return false
    end

    true
  end

  def validate_bank_account(account)
    return true if account.nil?
    return true if account.organization_id == month.organization_id

    errors.add(:base, FOREIGN_ACCOUNT)
    false
  end

  def validate_pdf(file, required:)
    if file.blank?
      return true unless required

      errors.add(:base, MISSING_PDF)
      return false
    end

    unless pdf_file?(file)
      errors.add(:base, INVALID_PDF)
      return false
    end

    if file_size_of(file) > MAX_BYTES
      errors.add(:base, OVERSIZE)
      return false
    end

    true
  end

  def duplicate_package_slug?(candidate_slug, exclude_id: nil)
    scope = month.auxiliary_statements.where(package_slug: candidate_slug)
    scope = scope.where.not(id: exclude_id) if exclude_id
    scope.exists?
  end

  def pdf_file?(file)
    return false unless File.extname(filename_of(file)).downcase == PDF_EXT

    type = content_type_of(file)
    type.blank? || ALLOWED_CONTENT_TYPES.include?(type)
  end

  def filename_of(file)
    if file.respond_to?(:original_filename)
      file.original_filename.to_s
    elsif file.is_a?(Hash)
      (file[:filename] || file["filename"]).to_s
    elsif file.respond_to?(:path)
      File.basename(file.path.to_s)
    else
      ""
    end
  end

  def content_type_of(file)
    if file.respond_to?(:content_type)
      file.content_type.to_s.downcase
    elsif file.is_a?(Hash)
      (file[:content_type] || file["content_type"]).to_s.downcase
    else
      ""
    end
  end

  def file_size_of(file)
    if file.respond_to?(:size) && file.size
      file.size
    elsif file.is_a?(Hash) && (io = file[:io] || file["io"])
      if io.respond_to?(:size)
        io.size
      else
        bytes = io.read
        io.rewind if io.respond_to?(:rewind)
        bytes.bytesize
      end
    elsif file.respond_to?(:read)
      bytes = file.read
      file.rewind if file.respond_to?(:rewind)
      bytes.bytesize
    else
      0
    end
  end
end
