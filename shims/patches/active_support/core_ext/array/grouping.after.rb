
# corundum: the original appends a group, then pads it through a second
# reference (`groups << last_group = slice(...)`; `last_group << fill_with`);
# with values, the padding is done before the group goes in
class Array
  def in_groups(number, fill_with = nil, &block)
    division = size.div number
    modulo = size % number

    groups = []
    start = 0

    number.times do |index|
      length = division + (modulo > 0 && modulo > index ? 1 : 0)
      group = slice(start, length)
      group << fill_with if fill_with != false && modulo > 0 && length == division
      groups << group
      start += length
    end

    if block_given?
      groups.each(&block)
    else
      groups
    end
  end
end
