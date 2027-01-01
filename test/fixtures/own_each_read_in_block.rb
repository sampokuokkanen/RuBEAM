# an object whose each counts, read by the block it's given (`total` and `[]` change their object in other classes)
class Report
  attr_reader :runs
  attr_accessor :seen
  def initialize(rows) = (@rows = rows; @runs = 0)
  def each
    @runs += 1
    @rows.each { |r| yield r }
  end
  def total(r) = r * @rows.size
  def [](i) = @rows[i]
end
class Cart
  def initialize = @sums = {}
  def total(r) = @sums[r] = r
  def [](k) = (@h ||= {})[k] = k
end
report = Report.new([1, 2])
report.each { |r| puts "#{r} of #{report.total(r)} #{report[0]}" }
report.each { |r| next if r == 1; puts report.total(r) }
p report.runs
copy = report.dup
copy.each { |r| report.seen = r }
p report.seen, report.runs, copy.runs
