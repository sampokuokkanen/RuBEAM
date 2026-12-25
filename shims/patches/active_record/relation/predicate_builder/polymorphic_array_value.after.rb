# Corundum: Rails takes a group out of the Hash and adds ids to it there
# (`group = groups[key] ||= …; group.last << ids`). A value taken out is a copy,
# and the ids were lost: `Note.where(about: post)` found nothing. The group goes
# back into the Hash here.
module ActiveRecord
  class PredicateBuilder
    class PolymorphicArrayValue
      private
        def route_groups
          values.each_with_object({}) do |value, groups|
            route = route_for(value)
            fixed_values = route ? route.origin_fixed_values : {}
            origin_key = route ? route.origin_key.name : reference_key_name

            key = [fixed_values, origin_key]
            ids = groups[key] ? groups[key][2] : []
            id = convert_to_id(value, route)
            ids += value.is_a?(Relation) && route.destination_key.composite? ? id : [id]
            groups[key] = [fixed_values, origin_key, ids]
          end
        end
    end
  end
end
