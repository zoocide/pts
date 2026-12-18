use strict;
use warnings;
use utf8;
use Cwd qw(abs_path);
use Encode qw(encode_utf8);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec::Functions qw(catfile catdir);
use File::Temp qw(tempdir);
use IPC::Open3;
use Test::More;

my $pts = abs_path(catfile(dirname(__FILE__), '..', '..', 'bin', 'pts.pl'));
my $dir = tempdir(CLEANUP => 1);
make_path(catdir($dir, 'Plugins'));
write_file(catfile($dir, 'Plugins', 'HelpEncodingFixture.pm'), <<'PLUGIN');
package Plugins::HelpEncodingFixture;
use strict;
use utf8;
use base qw(Plugins::Base);

sub on_prepare { die "help must not prepare tasks"; }

sub help_message {
  my ($class, $task, %options) = @_;
  return pack('H*', 'cff0e8e2e5f2') if $task->get_var('', 'legacy', 0);
  return $options{inline}
    ? "Summary supplied by plugin\r\nNot part of short help"
    : "Full explanation\nSecond paragraph"
    if $task->get_var('', 'custom_short', 0);
  return "\r\n \r\n  Legacy summary  \r\nSecond paragraph"
    if $task->get_var('', 'multiline', 0);
  return 'Привет из справки';
}

1;
PLUGIN
write_file(catfile($dir, 'unicode-help.conf'), "plugin = HelpEncodingFixture\n");
write_file(catfile($dir, 'legacy-help.conf'), "plugin = HelpEncodingFixture\nlegacy = 1\n");

sub write_file {
  my ($path, $contents) = @_;
  open my $file, '>:encoding(UTF-8)', $path or die "$path: $!";
  print {$file} $contents;
  close $file or die "$path: $!";
}

sub run_help {
  my (@tasks) = @_;
  my $color = @tasks && $tasks[0] eq '--color' ? shift(@tasks) : '--no-color';
  my $error_path = catfile($dir, "stderr.txt");
  open my $error_file, ">:raw", $error_path or die "$error_path: $!";
  my $pid = open3(my $input, my $output, ">&" . fileno($error_file),
    $^X, $pts, '-g', $color, '-I', $dir, '-T', $dir, @tasks);
  close $input;
  binmode $output, ':raw';
  local $/;
  my $text = <$output> // '';
  waitpid $pid, 0;
  my $status = $? >> 8;
  close $error_file;
  open my $error, "<:raw", $error_path or die "$error_path: $!";
  my $warnings = <$error> // '';
  $text =~ s/\r\n/\n/g;
  return ($status, $text, $warnings);
}

my ($status, $text, $warnings) = run_help('help', 'unicode-help');
is($status, 0, 'Unicode help exits successfully');
is($text, encode_utf8("Привет из справки\n"), 'redirected Unicode help is UTF-8');
unlike($warnings, qr/Wide character in print/, 'Unicode help is encoded before printing');

($status, $text, $warnings) = run_help('help', 'legacy-help');
is($status, 0, 'legacy byte help exits successfully');
is($text, pack('H*', 'cff0e8e2e5f2') . "\n", 'legacy help bytes are unchanged');
# A task set is expanded by the real PTS CLI, including nested sets.
my $nested = catfile($dir, 'nested.set');
my $set = catfile($dir, 'test.set');
write_file($nested, "./legacy-help.conf\n");
chdir $dir or die "$dir: $!";
write_file($set, "# comment\n./unicode-help.conf\n\n./nested.set\n");

($status, $text, $warnings) = run_help('help:all', './test.set');
is($status, 0, 'help:all exits successfully without preparing tasks');
like($text, qr/^.*unicode-help:\n[^\n]+\n.*legacy-help:\n/m, 'task headings follow the order of the expanded set');
like($text, qr/\Q@{[pack('H*', 'cff0e8e2e5f2')]}\E/, 'help:all prints the second task description');
is($warnings, '', 'help:all causes no warnings');

($status, $text, $warnings) = run_help('help', './test.set');
is($status, 0, 'plain help also accepts a set');
unlike($text, qr/\Q@{[pack('H*', 'cff0e8e2e5f2')]}\E/, 'plain help still prints only the first description');
# Plugins may choose whether to supply a dedicated short description.
write_file(catfile($dir, 'short-help.conf'), "plugin = HelpEncodingFixture\ncustom_short = 1\n");
write_file(catfile($dir, 'multiline-help.conf'), "plugin = HelpEncodingFixture\nmultiline = 1\n");
write_file($nested, "./multiline-help.conf\n./unicode-help.conf\n./legacy-help.conf\n");
write_file($set, "./short-help.conf\n./nested.set\n");

($status, $text, $warnings) = run_help('help:all,inline', './test.set');
is($status, 0, 'help:all,inline exits successfully');
is($text,
  "./short-help:  # Summary supplied by plugin\n"
  . "./multiline-help:  # Legacy summary\n"
  . "./unicode-help:  # " . encode_utf8("\x{41f}\x{440}\x{438}\x{432}\x{435}\x{442} \x{438}\x{437} \x{441}\x{43f}\x{440}\x{430}\x{432}\x{43a}\x{438}") . "\n"
  . "./legacy-help:  # " . pack('H*', 'cff0e8e2e5f2') . "\n",
  'inline mode sends the flag to plugins and keeps only one nonempty line per task');
is($warnings, '', 'inline help causes no warnings');

($status, $text, $warnings) = run_help('help:inline', 'short-help');
is($text, "short-help:  # Summary supplied by plugin\n", 'inline can show a single task');
($status, $text, $warnings) = run_help('help', 'short-help');
is($text, "Full explanation\nSecond paragraph\n", 'normal help keeps the complete description');

# В сводке сохраняем служебные строки и показываем структуру вложенных групп.
write_file($nested, "seq\n./multiline-help.conf\nend_seq_seq\n./legacy-help.conf\nend_seq\n");
write_file($set, "config\nparallel\n./short-help.conf\n./nested.set\nend_parallel\nhelp\n");
($status, $text, $warnings) = run_help('help:all,inline', './test.set');
is($status, 0, 'compact help accepts all built-ins in a set');
is($text,
  "config\nparallel\n"
  . "  ./short-help:  # Summary supplied by plugin\n"
  . "  seq\n    ./multiline-help:  # Legacy summary\n"
  . "  end_seq_seq\n    ./legacy-help:  # " . pack('H*', 'cff0e8e2e5f2') . "\n"
  . "  end_seq\nend_parallel\nhelp\n",
  'compact help keeps bare control tasks and indents nested groups in order');

($status, $text, $warnings) = run_help('help:all,inline',
  'parallel', 'short-help', 'multiline-help', 'end_parallel');
is($text, "parallel\n  short-help:  # Summary supplied by plugin\n  multiline-help:  # Legacy summary\nend_parallel\n",
  'explicit task list uses the same compact layout as a set file');

($status, $text, $warnings) = run_help('help:all', './test.set');
like($text, qr/^config:\n.*^parallel:\n.*^end_parallel:\n.*^help:\n/ms,
  'full set help includes the built-ins');
($status, $text, $warnings) = run_help('help:inline', 'seq');
like($text, qr/^seq:  # /, 'explicit inline help for a built-in remains available');
($status, $text, $warnings) = run_help('help', 'seq');
like($text, qr/starts a sequential region/, 'explicit full help for a built-in remains available');
($status, $text, $warnings) = run_help('--help');
like($text.$warnings, qr/help:all,inline/, 'command-line help advertises the compact list');

# Проверяем цвета внутри самого описания, а не только в заголовке help:all.
my @markers = qw(parallel end_parallel seq end_seq end_seq_seq);
SKIP: {
  skip 'ANSI support is not installed', 10
    if $^O eq 'MSWin32' && !eval { require Win32::Console::ANSI; 1 };
  ($status, $text, $warnings) = run_help('--color', 'help:all', @markers);
  for my $name (@markers) {
    like($text, qr/The task '\e\[94m\Q$name\E\e\[m'/, "$name highlights its name inside help");
  }
  like($text, qr/Use '\e\[94mend_parallel\e\[m'/, 'referenced task names use the name color');
  like($text, qr/^\e\[94mparallel\e\[m:$/m, 'full help headings use the name color');
  my $plain;
  ($status, $plain, $warnings) = run_help('help:all', @markers);
  my $stripped = $text;
  $stripped =~ s/\e\[[0-9;]*m//g;
  is($plain, $stripped, '--no-color keeps the same descriptions without escape sequences');
  ($status, $text, $warnings) = run_help('--color', 'help:all,inline',
    'parallel', 'short-help', 'end_parallel');
  like($text, qr/^\e\[94mparallel\e\[m\n  \e\[94mshort-help\e\[m:/m,
    'compact help uses the name color for markers and regular tasks');
  ($status, $text, $warnings) = run_help('--color', 'help', 'config');
  like($text, qr/\e\[93mpts config:list\e\[m/, 'a full shell command keeps the code color');
}
write_file(catfile($dir, 'custom-seq.conf'), "plugin = Sequential\nhelp_message = My own description.\n");
($status, $text, $warnings) = run_help('help', 'custom-seq');
is($text, "My own description.\n", 'custom help is not replaced by a built-in description');

done_testing;
