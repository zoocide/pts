package Plugins::Sequential;
use strict;
use PtsColorScheme;

our $cont = 0;

sub help_message
{
  my ($class, $task) = @_;
  my $custom = $task->get_var('', 'help_message', undef);
  return $custom if defined $custom;

  my ($ci, $ce) = (clr_italic, clr_end);
  my $name = $task->id->short_id;
  if (!$task->get_var('', 'end', 0)) {
    return "The task '$ci$name$ce' starts a sequential region inside a parallel region.\n"
      ."Tasks in this region run in order.\n"
      ."Use '${ci}end_seq$ce' to end the region.";
  }
  if ($task->get_var('', 'add_seq', 0)) {
    return "The task '$ci$name$ce' ends the current sequential region and starts a new one.\n"
      ."It is a shorthand for '${ci}end_seq$ce' followed by '${ci}seq$ce'.";
  }
  return "The task '$ci$name$ce' ends the current sequential region.\n"
    ."The next task can run in parallel.\n"
    ."See also '${ci}seq$ce' and '${ci}end_seq_seq$ce'.";
}

# Plugins::Sequential->on_prepare($task, $cur_ind, \@all_tasks, \@task_list, $db);
sub on_prepare
{
  my $class = shift;
  my $task = shift;
  my $pind = \shift;
  # $_[0] - $all_tasks
  # $_[1] - $tasks_list
  # $_[2] - $db

  ## push into @all_tasks a seq task after the current ##
  # It is used in task end_seq_seq to start a new section immediately.
  if ($task->get_var('', 'add_seq', 0)) {
    my $seq_task = $_[2]->get_task('seq');
    splice @{$_[0]}, $$pind+1, 0, $seq_task;
  }

  ## end block ##
  if ($task->get_var('', 'end', 0)) {
    $cont = 0;
    return;
  }

  ## begin block ##
  local $cont = 1;

  my $i = $$pind+1; #< skip current task
  for (; $cont && $i < @{$_[0]}; $i++) {
    my $t = $_[0][$i];
    if (('Plugins::'.$t->plugin)->can('on_prepare')) {
      ('Plugins::'.$t->plugin)->on_prepare($t, $i, @_);
      next;
    }
    push @{$_[1]}, $t;
  }
  $$pind = $i - 1;
}

1
