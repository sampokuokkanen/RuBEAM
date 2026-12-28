# RuBEAM: enumerators are arrays, so `each_with_info.map` ran the scope of every
# element before the first was rendered, and all wrote into one. Here each is
# rendered in its own.
class Jbuilder::CollectionRenderer
  private
    def collection_with_template(view, template, layout, collection, &block)
      locals = @locals
      partial_iteration = ActionView::PartialIteration.new(collection.size)

      collection.each_with_info.map do |object, (path, as, counter, iteration)|
        locals[as]        = object
        locals[counter]   = partial_iteration.index
        locals[iteration] = partial_iteration

        item = template || find_template(path, @locals.keys + [as, counter, iteration])
        body = @scope.call { item.render(view, locals, implicit_locals: [counter, iteration], &block) }
        partial_iteration.iterate!
        build_rendered_template(body, item)
      end
    end
end
