require "active_support"
require "active_support/rails"
require "arel"
class FakeConn
  def quote_table_name(n) = "\"#{n}\""
  def quote_column_name(n) = "\"#{n}\""
  def quote(v) = v.is_a?(String) ? "'#{v}'" : v.to_s
  def cast_bound_value(v) = v
end
def sql(node)
  v = Arel::Visitors::SQLite.new(FakeConn.new)
  v.accept(node.respond_to?(:ast) ? node.ast : node, Arel::Collectors::SQLString.new).value
rescue => e
  "#{e.class}: #{e.message}"
end
t = Arel::Table.new(name: :users)
puts sql(t[:id].eq(1))
s = Arel::SelectManager.new(t)
s.project(t[Arel.star])
puts sql(s)
s = t.project(t[:id], t[:name])
puts sql(s)
puts sql(t.where(t[:age].gt(3)).project(Arel.sql("count(*)")))
puts sql(t.project(t[:id]).where(t[:name].eq("x").and(t[:age].in([1, 2]))).order(t[:id].desc).take(5).skip(2))
puts sql(t.join(Arel::Table.new(name: :posts)).on(t[:id].eq(Arel::Table.new(name: :posts)[:user_id])).project(Arel.star))
i = Arel::InsertManager.new(t)
i.insert([[t[:name], "bob"], [t[:age], 3]])
puts sql(i)
u = Arel::UpdateManager.new
u.table(t); u.set([[t[:name], "al"]]); u.where(t[:id].eq(1))
puts sql(u)
d = Arel::DeleteManager.new(t)
d.where(t[:id].eq(1))
puts sql(d)
