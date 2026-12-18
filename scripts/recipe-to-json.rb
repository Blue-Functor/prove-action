require "date"
require "json"
require "yaml"

path = ARGV.fetch(0)
data = YAML.safe_load(File.read(path), permitted_classes: [Date, Time], aliases: true)
abort "#{path}: expected a mapping with an apps key" unless data.is_a?(Hash) && data["apps"].is_a?(Hash)
puts JSON.generate(data)
