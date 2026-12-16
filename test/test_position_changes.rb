require 'helper'

ActiveRecord::Base.establish_connection(adapter: 'postgresql', database: 'acts_as_list_test')

class ReturningListItem < ActiveRecord::Base
  self.table_name = 'position_change_items'
  acts_as_list scope: :parent_id, return_position_changes: true
end

class DefaultListItem < ActiveRecord::Base
  self.table_name = 'position_change_items'
  acts_as_list scope: :parent_id
end

class PositionChangesTest < Minitest::Test
  def setup
    ActiveRecord::Base.connection.create_table :position_change_items, temporary: true do |t|
      t.integer :parent_id
      t.integer :position
      t.string :category
      t.datetime :updated_at
    end
    @first = ReturningListItem.create!(parent_id: 1)
    @second = ReturningListItem.create!(parent_id: 1)
    @other = ReturningListItem.create!(parent_id: 2)
    @second.update_column(:position, 5)
  end

  def teardown
    ActiveRecord::Base.connection.execute('DROP TABLE IF EXISTS pg_temp.position_change_items')
  end

  def test_returns_positions_for_all_rows_in_scope
    result = @second.update_positions
    assert_equal ['id', 'previous_position', 'position'], result.fields
    assert_equal [[@first.id, 1, 1], [@second.id, 5, 2]], result.values.map { |row| row.map(&:to_i) }.sort
    assert_equal 2, @second.reload.position
  end

  def test_delayed_update_returns_positions_when_executed
    def @second._execute_position_update!(statements, async: false)
      raise 'Expected delayed execution' unless async
      statements
    end

    lock_sql, update_sql = ActiveRecord::Acts::List.with_delayed_updates { @second.update_positions }
    assert_equal 5, @second.reload.position
    ReturningListItem.transaction do
      ReturningListItem.connection.execute(lock_sql)
      result = ReturningListItem.connection.execute(update_sql)
      assert_equal [[@first.id, 1, 1], [@second.id, 5, 2]], result.values.map { |row| row.map(&:to_i) }.sort
    end
  end

  def test_move_to_bottom_preserves_order_and_returns_original_positions
    @second.update_columns(position: 2, category: 'done')
    third = ReturningListItem.create!(parent_id: 1)
    fourth = ReturningListItem.create!(parent_id: 1)
    fourth.update_column(:category, 'done')
    @other.update_columns(position: 7, category: 'done')

    result = @first.update_positions(move_to_bottom: ReturningListItem.arel_table[:category].eq('done'))

    assert_equal [@first.id, third.id, @second.id, fourth.id],
      ReturningListItem.where(parent_id: 1).order(:position).pluck(:id)
    assert_equal [[@first.id, 1, 1], [@second.id, 2, 3], [third.id, 3, 2], [fourth.id, 4, 4]].sort,
      result.values.map { |row| row.map(&:to_i) }.sort
    assert_equal 7, @other.reload.position
  end

  def test_delayed_move_to_bottom_quotes_values_and_matches_at_execution
    def @first._execute_position_update!(statements, async: false)
      raise 'Expected delayed execution' unless async
      statements
    end

    predicate = ReturningListItem.arel_table[:category].eq("team's backlog")
    lock_sql, update_sql = ActiveRecord::Acts::List.with_delayed_updates do
      @first.update_positions(move_to_bottom: predicate)
    end
    @first.update_column(:category, "team's backlog")
    assert_equal 1, @first.reload.position

    ReturningListItem.transaction do
      ReturningListItem.connection.execute(lock_sql)
      result = ReturningListItem.connection.execute(update_sql)
      assert_equal [[@first.id, 1, 2], [@second.id, 5, 1]], result.values.map { |row| row.map(&:to_i) }.sort
    end
  end

  def test_move_to_bottom_without_returning_positions
    item = DefaultListItem.find(@first.id)
    result = item.update_positions(move_to_bottom: DefaultListItem.arel_table[:id].eq(item.id))

    assert_empty result.fields
    assert_equal 2, item.reload.position
    assert_equal 1, @second.reload.position
  end

  def test_default_update_does_not_return_rows
    result = DefaultListItem.find(@second.id).update_positions
    assert_empty result.fields
    assert_equal 2, @second.reload.position
  end
end
