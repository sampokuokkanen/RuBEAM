require "pkg"
require_relative "lib/pkg/inner"
p Pkg::Calc.scaled([1, 2, 3]), Pkg::Box.new(4).doubled.v, Pkg::SCALE
