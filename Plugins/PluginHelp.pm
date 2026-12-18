package Plugins::PluginHelp;
use strict;
use Exceptions;
use Plugins::Base v0.7.2;
use base qw(Plugins::Base);
use PtsConfig;
use File::Spec::Functions qw(catfile);
use PtsColorScheme;
use Encode qw(encode find_encoding);

my ($ci, $cc, $ce, $ccom, $cdbg) = (clr_italic, clr_code, clr_end, clr_comment, clr_dbg);

sub help_message
{
  my $class = shift;
  my $task = shift;
  return $task->get_var('', 'help_message') if $task->has_var('', 'help_message');
  my $name = $task->id->short_id;
  return "The task $ci$name$ce displays task descriptions without executing the tasks."
    ."\n${cc}pts help a_task$ce shows the full description of one task."
    ."\n${cc}pts help:all ./test.set$ce shows full descriptions in task-set order, including built-in control tasks."
    ."\n${cc}pts help:all,inline ./test.set$ce shows one line per task, with indented groups and bare control markers."
    ."\n${cc}pts help:inline a_task$ce shows a single summary, even for a built-in task."
    ."\n${cc}pts --help$ce shows command-line options."
    ."\n${cc}pts help:doc$ce opens the HTML documentation.";
}

# Plugins::PluginHelp->on_prepare($task, $cur_ind, \@all_tasks, \@task_list, $db);
sub on_prepare
{
  my $class = shift;
  my $self_task = shift;
  my $pind = \shift;
  # $_[0] - $all_tasks - input list of tasks
  # $_[1] - $tasks_list - output execution tree
  # $_[2] - $db

  if ($self_task->get_var('', 'doc', 0)) {
    my $html_fname = catfile(PtsConfig::doc_dir, 'html', 'index.html');
    my $conf = $_[2]->get_task('config')->data;
    my $browser = $conf->get_var('help', 'browser', '');
    my $timeout = $conf->get_var('help', 'timeout', 1);
    if (-f $html_fname) {
      #system_timeout($html_fname, 1);
      $browser = qq("$browser" ) if $browser;
      if (my $r = system_timeout_simple("$browser$html_fname", $timeout)) {
        ## error ##
        print_out("You can set the browser to use with the command ${cc}pts \"config:help::browser='a path/to a browser'\"$ce.\n");
        print_out("Also, if you use a console browser (like ${ci}lynx$ce) it is necessary to disable timeout with the command ${cc}pts config:help::timeout=0$ce.\n");
        print_out("Otherwise, it will be killed after a short time.\n");
      }
    } else {
      warn "File '$html_fname' does not exist.\n";
    }

    ## erase task list ##
    @{$_[0]} = ();
    @{$_[1]} = ();
    $$pind = 0;
    return;
  }

  my $i = $$pind + 1; #< next task index;
  my $next_task = $_[0][$i];
  my $inline = $self_task->get_var('', 'inline', 0);
  if (defined($next_task) && $self_task->get_var('', 'all', 0)) {
    # Список уже развёрнут PTS, в том числе вложенные наборы.
    # Читаем справку напрямую, не подготавливая и не запуская задачи.
    my $all_tasks = $_[0];
    if ($inline) {
      $class->print_inline_list(@$all_tasks[$i .. $#$all_tasks]);
    }
    else {
      for my $task (@$all_tasks[$i .. $#$all_tasks]) {
        print format_help_output($cc.$task->id.$ce.":"), "\n";
        $class->print_help_message($task, 0);
      }
    }
  }
  elsif (defined $next_task) {
    $class->print_help_message($next_task, $inline);
  }
  else {
    $class->print_help_message($self_task, $inline);
  }

  ## erase task list ##
  @{$_[0]} = ();
  @{$_[1]} = ();
  $$pind = 0;
}

sub print_inline_list
{
  my ($class, @tasks) = @_;
  my @groups;
  for my $task (@tasks) {
    my $plugin = $task->plugin;
    # Для отступов читаем те же границы групп, что и при обычном запуске.
    # Хуки подготовки не вызываем: справка показывает структуру, но не запускает задания.
    my $parallel = $plugin eq 'Parallel';
    my $seq = $plugin eq 'Sequential';
    my $ends = $parallel ? !$task->get_var('', 'in_parallel', 0)
             : $seq ? $task->get_var('', 'end', 0) : 0;
    my $starts = $parallel ? !$ends : $seq && (!$ends || $task->get_var('', 'add_seq', 0));
    if ($ends && grep { $_ eq $plugin } @groups) {
      # Маркер закрытия и end_seq_seq стоят на том же уровне, что и начало группы.
      pop @groups while $groups[-1] ne $plugin;
      pop @groups;
    }
    my $indent = '  ' x @groups;
    if ($parallel || $seq || $task->get_var('', 'inline_help_label_only', 0)) {
      print format_help_output($indent.$cdbg.$task->id.$ce), "\n";
    }
    else {
      $class->print_help_message($task, 1, $indent);
    }
    push @groups, $plugin if $starts;
  }
}

sub print_help_message
{
  my $class = shift;
  my ($task, $inline, $indent) = @_;
  $indent //= '';
  my $msg;
  if ($task->plugin_can('help_message')) {
    # Обычный вызов не меняется: новый параметр нужен только для короткой справки.
    my @options = $inline ? (inline => 1) : ();
    try { $msg = $task->plugin_class->help_message($task, @options) }
    catch { $msg = $@ };
  }
  else {
    $msg = "The task '$cc".($task->id)."$ce' does not have a description.";
    $msg .= "\n${ccom}config = ".$task->filename.$ce;
    $msg .= "\n${ccom}plugin = $ci".$task->plugin."$ce$ccom [".package_filename($task->plugin_class)."]$ce";
  }
  if ($inline) {
    # Старые плагины могут вернуть полную справку: оставляем первую непустую строку.
    my ($summary) = grep { /\S/ } split /\r\n|\n|\r/, $msg // '';
    $summary //= 'No short description.';
    $summary =~ s/^\h+|\h+$//g;

    # Форматируем заголовок и текст отдельно: старые плагины могут вернуть готовые байты.
    # Сбрасываем цвет даже тогда, когда закрывающий маркер был на отброшенной строке.
    print format_help_output($indent.$cc.$task->id.$ce.":  ".$ccom."# ".$ce),
          format_help_output($summary), $ce, "\n";
    return;
  }
  print format_help_output($msg), "\n";
}

# Плагины могут возвращать Unicode или уже закодированные байты.
# Старые байтовые сообщения не меняем; кодируем только символьный текст.
sub format_help_output
{
  my ($msg) = @_;
  return $msg unless defined($msg) && utf8::is_utf8($msg);
  # Если у STDOUT уже настроен текстовый слой, он сам закодирует Unicode.
  return $msg if grep { /^(?:utf8|encoding\()/ } PerlIO::get_layers(*STDOUT);

  # При перенаправлении нет кодовой страницы консоли: используем UTF-8.
  my $encoding = 'UTF-8';
  if ($^O eq 'MSWin32' && -t STDOUT) {
    require Win32;
    my $cp = Win32::GetConsoleOutputCP();
    if ($cp && ($cp == 65001 || find_encoding("cp$cp"))) {
      $encoding = "cp$cp" if $cp != 65001;
      # Старый ANSI-модуль смещает курсор по числу байтов перекодированного текста.
      # Когда обе стороны используют страницу консоли, пересчёта длины нет.
      Win32::Console::ANSI::ScriptCP($cp) if Win32::Console::ANSI->can('ScriptCP');
    }
  }
  return encode($encoding, $msg);
}


sub package_filename
{
  my $package = shift;
  my $fname = $package;
  $fname =~ s#::#/#g;
  $fname .= '.pm';
  exists $INC{$fname} or return undef;
  return $INC{$fname}
}

sub system_timeout
{
  my ($cmd, $timeout) = @_;
  $timeout >= 1 or die "timeout must be not less than 1 second\n";
  my $pid = fork;

  if (!$pid) {
    ## child ##
    dbg1 and dprint("system($cmd)");
    system($cmd);
    exit 0;
  }

  ## parent ##
  dbg1 and dprint("$pid forked child started");
  local $SIG{ALRM} = sub {
    dbg2 and dprint("killing the $pid forked process");
    kill 'KILL', $pid;
  };
  alarm($timeout);
  dbg2 and dprint("waiting for $pid forked child");
  my $wp = waitpid($pid, 0);
  if ($wp == $pid) {
    dbg2 and dprint("forked child $wp finished");
  }
  elsif ($wp == -1) {
    dbg2 and dprint("there is no $pid forked child");
  }
  else {
    dbg2 and dprint("an unexpected process $wp encountered");
  }
  alarm(0);
}

sub system_timeout_simple
{
  my ($cmd, $timeout) = @_;
  local $SIG{ALRM} = sub {
    throw Exception => 'timeout';
  };
  my $ret = 0;
  try {
    alarm($timeout);
    dbg1 and dprint("system($cmd)");
    $ret = system($cmd);
    alarm(0);
  }
  catch {
    dbg2 and dprint($@);
  } 'Exception',
  catch {
    print_out("$@");
    $ret = -1;
  };
  $ret
}

1
