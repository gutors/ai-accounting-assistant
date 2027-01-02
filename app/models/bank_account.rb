class BankAccount < ApplicationRecord
  EXPECTED_AUXILIARY_MAX_LENGTH = 100
  EXPECTED_AUXILIARY_TOO_LONG = "Cada extrato auxiliar esperado pode ter no máximo #{EXPECTED_AUXILIARY_MAX_LENGTH} caracteres"
  EXPECTED_AUXILIARY_INVALID = "Informe nomes válidos para os extratos auxiliares esperados"

  belongs_to :organization
  belongs_to :bank

  has_many :bank_statements, dependent: :restrict_with_exception
  has_many :auxiliary_statements, dependent: :restrict_with_exception

  before_validation :assign_slug
  before_validation :normalize_coordinates

  validates :name, presence: true, uniqueness: { scope: :organization_id }
  validates :slug, presence: true, uniqueness: { scope: :organization_id }
  validate :validate_expected_auxiliary_statements

  def self.normalize_expected_auxiliary_statements(value)
    raw_items = case value
    when String
      value.split(/\r?\n/)
    when Array
      value.flat_map { |entry| entry.to_s.split(/\r?\n/) }
    else
      []
    end

    seen = {}
    raw_items.each_with_object([]) do |item, list|
      cleaned = item.to_s.strip
      next if cleaned.blank?

      key = cleaned.downcase
      next if seen[key]

      seen[key] = true
      list << cleaned
    end
  end

  def self.create_for(organization:, name:, compe:, coordinates: nil, expected_auxiliary_statements: [])
    record = new(
      organization: organization,
      bank: Bank.find_by(compe: compe),
      name: name.to_s.strip.presence,
      coordinates: coordinates,
      expected_auxiliary_statements: expected_auxiliary_statements
    )
    record.save
    record
  rescue ActiveRecord::RecordNotUnique
    record.errors.add(:name, :taken)
    record
  end

  def expected_auxiliary_statements=(value)
    super(self.class.normalize_expected_auxiliary_statements(value))
  end

  def apply_from(params)
    self.name = params[:name].to_s.strip.presence if params.key?(:name)
    self.coordinates = params[:coordinates] if params.key?(:coordinates)
    if params.key?(:compe)
      self.bank = Bank.find_by(compe: params[:compe])
    end
    if params.key?(:active)
      self.active = ActiveModel::Type::Boolean.new.cast(params[:active])
    end
    if params.key?(:expected_auxiliary_statements)
      self.expected_auxiliary_statements = params[:expected_auxiliary_statements]
    end
    save
  rescue ActiveRecord::RecordNotUnique
    errors.add(:name, :taken)
    false
  end

  private

  def assign_slug
    self.slug = ActiveSupport::Inflector.parameterize(name.to_s).presence
  end

  def normalize_coordinates
    self.coordinates = coordinates.to_s.strip.presence
  end

  def validate_expected_auxiliary_statements
    Array(expected_auxiliary_statements).each do |label|
      if label.length > EXPECTED_AUXILIARY_MAX_LENGTH
        errors.add(:expected_auxiliary_statements, EXPECTED_AUXILIARY_TOO_LONG)
        return
      end

      if AuxiliaryStatement.slug_for(label).blank?
        errors.add(:expected_auxiliary_statements, EXPECTED_AUXILIARY_INVALID)
        return
      end
    end
  end
end
