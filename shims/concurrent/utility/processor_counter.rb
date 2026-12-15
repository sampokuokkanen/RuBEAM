# Concurrent.processor_count for Corundum: the BEAM's online schedulers.
module Concurrent
  def self.processor_count = __native__(:Server, :schedulers)
  def self.physical_processor_count = processor_count
  def self.available_processor_count = processor_count.to_f
end
