defmodule RuBEAM.DeviseTest do
  use ExUnit.Case, async: true

  # the tree without its line numbers, `A::B` however it's written
  defp tree(src), do: src |> RuBEAM.Parser.parse!("model.rb") |> bare()
  defp bare(%{"type" => "constant_read_node", "name" => n}), do: {:const, nil, n}
  defp bare(%{"type" => "constant_path_node", "parent" => p, "name" => n}), do: {:const, p && bare(p), n}
  defp bare(%{} = n), do: for({k, v} <- n, k != "line", v != nil, into: %{}, do: {k, bare(v)})
  defp bare(l) when is_list(l), do: Enum.map(l, &bare/1)
  defp bare(x), do: x

  defp written_out(src), do: src |> RuBEAM.Parser.parse!("model.rb") |> RuBEAM.Devise.written_out() |> bare()

  test "each module with its class methods and settings, in Devise's order" do
    assert written_out("""
           class User < Base
             before
             devise :lockable, :trackable, :validatable, password_length: 8..20, maximum_attempts: LIMIT, own: 1
             after_it
           end
           """) ==
             tree("""
             class User < Base
               before
               include Devise::Orm::DirtyTrackingActiveRecordMethods
               include Devise::Models::Authenticatable
               extend Devise::Models::Validatable::ClassMethods
               self.password_length = 8..20
               include Devise::Models::Validatable
               extend Devise::Models::Lockable::ClassMethods
               self.maximum_attempts = LIMIT
               include Devise::Models::Lockable
               include Devise::Models::Trackable
               self.devise_modules = self.devise_modules | [:validatable, :lockable, :trackable]
               self.own = 1
               after_it
             end
             """)
  end

  test "a call that isn't all known names stays" do
    for call <- ["devise :validatable, :two_factor", "devise(*MODULES)", "devise :lockable, **settings", "User.devise :lockable", "devise"] do
      src = "class User\n  #{call}\nend\n"
      assert written_out(src) == tree(src)
    end
  end
end
