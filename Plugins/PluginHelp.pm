package Plugins::PluginHelp;
use strict;
use Exceptions;
use Plugins::Base v0.7.2;
use base qw(Plugins::Base);
use PtsConfig;
use File::Spec::Functions qw(catfile);
use PtsColorScheme;
use Encode qw(encode find_encoding);

my ($ci, $cc, $ce, $ccom) = (clr_italic, clr_code, clr_end, clr_comment);

sub help_message
{
  my $class = shift;
  my $task = shift;
  return $task->get_var('', 'help_message') if $task->has_var('', 'help_message');
  my $name = $task->id->short_id;
  return "The task $ci$name$ce shows information about the first following task and interrupts execution."
    ."\nUse command ${cc}pts help a_task$ce to see the description of ${ci}a_task$ce task."
    ."\nUse command ${cc}pts help:all ./test.set$ce to see descriptions of all tasks in the set without running them."
    ."\nUse command ${cc}pts help:all,inline ./test.set$ce to show one line per task."
    ."\nUse command ${cc}pts --help$ce to see the help message about ${ci}pts$ce itself."
    ."\nUse command ${cc}pts help:doc$ce to see the HTML documentation.";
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
    for my $index ($i .. $#$all_tasks) {
      my $task = $all_tasks->[$index];
      print format_help_output($cc.$task->id.$ce.":"), "\n" unless $inline;
      $class->print_help_message($task, $inline);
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

sub print_help_message
{
  my $class = shift;
  my ($task, $inline) = @_;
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
    print format_help_output($cc.$task->id.$ce.":  ".$ccom."# ".$ce),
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
