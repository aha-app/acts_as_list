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
      t.datetime :updated_at
    end
    @first = ReturningListItem.create!(parent_id: 1)
    @second = ReturningListItem.create!(parent_id: 1)
    ReturningListItem.create!(parent_id: 2)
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

  def test_default_update_does_not_return_rows
    result = DefaultListItem.find(@second.id).update_positions
    assert_empty result.fields
    assert_equal 2, @second.reload.position
  end
end
