#!/usr/bin/env perl
# frontend/cui.pl: one box of the installers' front end, drawn with the Perl
# module Curses::UI. frontend/ui.sh runs it where that is the program for
# menus: on NetBSD, whose dialog draws its boxes with pieces missing.
#
# It takes the boxes the way dialog does, so that ui.sh asks all its
# programs alike:
#
#   cui.pl [--backtitle TEXT] [--title TEXT] [--default-item TAG]
#          [--defaultno] --msgbox TEXT ROWS COLUMNS
#                        --yesno TEXT ROWS COLUMNS
#                        --inputbox TEXT ROWS COLUMNS [DEFAULT]
#                        --passwordbox TEXT ROWS COLUMNS [DEFAULT]
#                        --menu TEXT ROWS COLUMNS LIST-ROWS TAG LABEL ...
#                        --checklist TEXT ROWS COLUMNS LIST-ROWS
#                                    TAG LABEL on|off ...
#
# ROWS and LIST-ROWS are taken and not used: a box is as tall as what is in
# it, and no taller than the terminal. The box is drawn on standard output,
# the terminal. The answer (what was typed, the tag chosen, or the tags
# ticked with a space between them) goes to file descriptor 3, or to
# standard error where there is none, without a newline.
# Status 0 for OK and yes, 1 for Cancel and no, 255 for Esc and Ctrl-C; 2
# for arguments it cannot use.
#
# A password is shown as stars. The look is plain: no colours, and borders
# of +, - and |, which every terminal draws the same.
use strict;
use warnings;

my %o = (backtitle => '', title => '', default => undef, defaultno => 0, yes => 'Yes', no => 'No');
my ($kind, $text, $cols, $initial, @items, @ticked);
while (@ARGV) {
    my $a = shift @ARGV;
    if    ($a eq '--backtitle')    { $o{backtitle} = shift @ARGV }
    elsif ($a eq '--title')        { $o{title}     = shift @ARGV }
    elsif ($a eq '--default-item') { $o{default}   = shift @ARGV }
    elsif ($a eq '--defaultno')    { $o{defaultno} = 1 }
    elsif ($a eq '--yes-label')    { $o{yes} = shift @ARGV }
    elsif ($a eq '--no-label')     { $o{no}  = shift @ARGV }
    # options of dialog's that mean nothing here
    elsif ($a =~ /^--(?:no-tags|no-collapse|cr-wrap|scrolltext|insecure)$/) { }
    elsif ($a =~ /^--(msgbox|yesno|inputbox|passwordbox|menu|checklist)$/) {
        $kind = $1;
        ($text, undef, $cols) = splice @ARGV, 0, 3;
        if ($kind eq 'menu') { shift @ARGV; @items = @ARGV }
        elsif ($kind eq 'checklist') {
            # (kept as a menu's pairs; which are ticked, beside them)
            shift @ARGV;
            usage('a checklist needs TAG LABEL on|off for each line') if !@ARGV || @ARGV % 3;
            while (my ($tag, $label, $on) = splice @ARGV, 0, 3) {
                push @items, $tag, $label;
                push @ticked, ($on eq 'on' ? 1 : 0);
            }
        }
        else { $initial = shift @ARGV }
        @ARGV = ();
    }
    else { usage("unknown argument: $a") }
}
usage('no box was asked for') unless defined $kind;
usage('a box needs TEXT ROWS COLUMNS') unless defined $cols && $cols =~ /^\d+$/;
usage('a menu needs TAG LABEL pairs') if $kind eq 'menu' && (!@items || @items % 2);
my $has_list = $kind eq 'menu' || $kind eq 'checklist';
$initial = '' unless defined $initial;

sub usage {
    print STDERR "cui.pl: $_[0]\n";
    exit 2;
}

# finish STATUS [ANSWER [MESSAGE]]: out of curses, the answer written (and
# the message said), and gone at once, without Perl's own way out: on
# NetBSD (seen on 11.1), a Perl that has had a Curses::UI screen up runs
# its END blocks and then never ends, and the shell that asked waits for
# it for good. Any other way out, once the screen is up, ends so too.
my $cui;
sub finish {
    my ($status, $answer, $message) = @_;
    eval { $cui->leave_curses } if $cui;
    if (defined $answer) {
        my $out;
        open($out, '>&=', 3) or open($out, '>&', \*STDERR) or $status = 2;
        if ($out) {
            print {$out} $answer;
            close $out;
        }
    }
    print STDERR $message if defined $message;
    require POSIX;
    POSIX::_exit($status);
}
END { finish($Curses::UI::screen_too_small ? 255 : $?) if $cui }
# (anything Perl dies of while the box is up: said once the terminal is
# the user's again)
$SIG{__DIE__} = sub {
    return if $^S || !$cui;
    finish(255, undef, "cui.pl: $_[0]");
};

# Keys that come faster than they are read, as pasted text does: a field
# of Curses::UI takes the letters among them and drops the rest, so a
# password pasted with its line end would wait for a second Enter. Here
# such a key ends what is taken as pasted, and is then read as typed.
{
    package Maia::Field;
    sub get_key {
        my $this = shift;
        my $key  = $this->Curses::UI::Common::get_key(@_);
        my $does = $this->{-bindings}->{$key};
        if (defined $does && $does ne 'add-string') {
            $this->root->feedkey($key);
            return '-1';
        }
        return $key;
    }
    package Maia::Field::Curses::UI::TextEntry;
    our @ISA = ('Maia::Field', 'Curses::UI::TextEntry');
    package Maia::Field::Curses::UI::PasswordEntry;
    our @ISA = ('Maia::Field', 'Curses::UI::PasswordEntry');
}

require Curses;
Curses->import;
require Curses::UI;
require Curses::UI::Common;
Curses::UI::Common->import;

# Curses::UI asks the terminal's file whether a key is waiting, before it
# has curses read one. Keys that curses has read already, when several came
# together (pasted text, or the letters an arrow key sends), are then not
# seen until the next key is pressed, and the Esc that begins an arrow
# key's letters is taken for Esc alone. Here curses itself is asked.
{
    no warnings qw(redefine once);
    *Curses::UI::Common::char_read = sub (;$) {
        my ($this, $wait) = @_;
        my $screen = $this->root->{-canvasscr};
        noecho();
        raw();
        $screen->keypad(1);
        $screen->timeout(defined $wait && $wait >= 0 ? int($wait * 1000) : -1);
        my $key = $screen->getch();
        return defined $key ? $key : '-1';
    };
}
# (how long curses waits after Esc for the rest of a key's letters, in
# thousandths of a second: the default of some is a whole second)
$ENV{ESCDELAY} = 200 unless defined $ENV{ESCDELAY};

# A terminal with a second screen for programs like this one shows its
# first screen again for a moment after each box: cleared, that is a blank
# moment, and not the lines from before the questions.
{
    local $| = 1;
    print "\e[H\e[2J";
}

$cui = Curses::UI->new(
    -color_support => 0,
    -mouse_support => 0,
    -compat        => 1,
);
my ($rows, $width) = ($cui->height, $cui->width);

# The box: COLUMNS wide where the terminal has them; the text wrapped to
# fit, with a space each side
my $box_w = $cols > $width ? $width : $cols;
$box_w = 20 if $box_w < 20;
my $in_w  = $box_w - 4;
my @lines = wrapped($text, $in_w);

my $count  = @items / 2;
my $has_field = $kind eq 'inputbox' || $kind eq 'passwordbox';
# Rows of a box that are not its text: its border, a line above the buttons
# and the buttons; and a blank line between the text and the list or the
# field. The terminal's first line is for the title of the installer.
my $fixed = 2 + 2 + ((($has_list || $has_field) && @lines) ? 1 : 0);
my $list_h = $count;
if ($has_list && $fixed + $list_h + @lines > $rows - 1) {
    # a list longer than there is room for scrolls, under three lines of text
    my $keep = @lines < 3 ? @lines : 3;
    $list_h = $rows - 1 - $fixed - $keep;
    $list_h = 1 if $list_h < 1;
    $list_h = $count if $list_h > $count;
}
$fixed += $has_list ? $list_h : $has_field ? 3 : 0;
my $text_h = @lines;
my $scrolls = $text_h > $rows - 1 - $fixed;
if ($scrolls) {
    # a text taller than there is room for scrolls, over a line that says so
    $fixed += 1;
    $text_h = $rows - 1 - $fixed;
    $text_h = 1 if $text_h < 1;
}
my $top = 0;

my $back = $cui->add('back', 'Window');
$back->add('name', 'Label', -x => 1, -y => 0, -text => $o{backtitle}, -width => $width - 2);

my $box = $cui->add(
    'box', 'Window',
    -border => 1,
    -title  => $o{title},
    -width  => $box_w,
    -height => $fixed + $text_h,
    -x      => int(($width - $box_w) / 2),
    -y      => 1 + int(($rows - 1 - $fixed - $text_h) / 2),
);

my ($view, $hint);
my $y = 0;
if (@lines) {
    $view = $box->add(
        'text', 'TextViewer',
        -x => 1, -y => 0, -width => $in_w + 1, -height => $text_h,
        -text => shown(), -focusable => 0,
    );
    $y = $text_h;
    $hint = $box->add('hint', 'Label', -x => 1, -y => $y++, -width => $in_w, -text => hint())
        if $scrolls;
    $y++;
}

my ($status, $answer) = (255, '');
my ($field, $list);
my @tags = map { $items[2 * $_] } 0 .. $count - 1;

sub done { ($status) = @_; $box->loose_focus }
sub ok {
    $answer = $field->get if $field;
    $answer = $tags[$list->get_active_id] if $list && $kind eq 'menu';
    $answer = join ' ', map { $tags[$_] } sort { $a <=> $b } $list->id if $list && $kind eq 'checklist';
    done(0);
}

if ($has_field) {
    $field = $box->add(
        'field', $kind eq 'passwordbox' ? 'PasswordEntry' : 'TextEntry',
        -x => 1, -y => $y, -width => $in_w, -border => 1,
        -text => $initial, -pos => length $initial,
    );
    $field->set_binding(\&ok, KEY_ENTER());
    bless $field, 'Maia::Field::' . ref $field;
    $y += 3;
}
elsif ($kind eq 'menu') {
    my ($at) = grep { defined $o{default} && $tags[$_] eq $o{default} } 0 .. $#tags;
    $at = 0 unless defined $at;
    $list = $box->add(
        'list', 'Listbox',
        -x => 1, -y => $y, -width => $in_w, -height => $list_h,
        -values => [0 .. $#tags], -labels => { map { $_ => $items[2 * $_ + 1] } 0 .. $#tags },
        -radio => 1, -selected => $at, -vscrollbar => ($count > $list_h ? 1 : 0),
    );
    $list->{-ypos} = $at;
    # the mark goes with the line the cursor is on: that line is the choice
    my $move = sub {
        my $how = shift;
        return sub {
            $list->$how();
            $list->{-selected} = $list->{-ypos};
            $list->draw;
        };
    };
    # (with the letters an arrow key sends, on a terminal that sends them
    # otherwise than its name says it does)
    $list->set_binding($move->('option_next'),     KEY_DOWN(),  'j', "\e[B", "\eOB");
    $list->set_binding($move->('option_prev'),     KEY_UP(),    'k', "\e[A", "\eOA");
    $list->set_binding($move->('option_nextpage'), KEY_NPAGE());
    $list->set_binding($move->('option_prevpage'), KEY_PPAGE());
    $list->set_binding($move->('option_first'),    KEY_HOME());
    $list->set_binding($move->('option_last'),     KEY_END());
    $list->set_binding(\&ok, KEY_ENTER(), CUI_SPACE(), KEY_RIGHT());
    # not a list to search in or to tick: these keys do nothing
    $list->set_binding(sub { }, 'h', 'l', '1', 'y', '0', 'n', '/', '?', KEY_LEFT());
    $y += $list_h;
}
elsif ($kind eq 'checklist') {
    # a list to tick: the space bar ticks the line the cursor is on and
    # takes the tick away; Enter is OK
    $list = $box->add(
        'list', 'Listbox',
        -x => 1, -y => $y, -width => $in_w, -height => $list_h,
        -values => [0 .. $#tags], -labels => { map { $_ => $items[2 * $_ + 1] } 0 .. $#tags },
        -multi => 1, -selected => { map { $_ => 1 } grep { $ticked[$_] } 0 .. $#tags },
        -vscrollbar => ($count > $list_h ? 1 : 0),
    );
    $list->set_binding('option-next', "\e[B", "\eOB");
    $list->set_binding('option-prev', "\e[A", "\eOA");
    $list->set_binding(\&ok, KEY_ENTER());
    $list->set_binding(sub { }, 'h', 'l', '/', '?', KEY_LEFT(), KEY_RIGHT());
    $y += $list_h;
}

my @buttons =
      $kind eq 'msgbox' ? ({ -label => '< OK >', -onpress => \&ok })
    : $kind eq 'yesno'  ? ({ -label => "< $o{yes} >", -onpress => sub { done(0) } },
                           { -label => "< $o{no} >",  -onpress => sub { done(1) } })
    :                     ({ -label => '< OK >', -onpress => \&ok },
                           { -label => '< Cancel >', -onpress => sub { done(1) } });
my $buttons = $box->add(
    'buttons', 'Buttonbox',
    -x => 1, -y => $y + ($field || $list ? 1 : 0), -width => $in_w,
    -buttons => \@buttons, -buttonalignment => 'middle',
    -selected => ($kind eq 'yesno' && $o{defaultno} ? 1 : 0),
);

$buttons->set_binding('next',     "\e[C", "\eOC");
$buttons->set_binding('previous', "\e[D", "\eOD");

# A text taller than its box: Page Up and Page Down move through it from
# anywhere in the box; so do the arrows up and down where they have no
# other use, on the buttons of a note or of a yes or no.
if ($scrolls) {
    my $scroll = sub {
        my $by = shift;
        return sub {
            $top += $by;
            $top = @lines - $text_h if $top > @lines - $text_h;
            $top = 0 if $top < 0;
            $view->text(shown());
            $view->draw;
            $hint->text(hint());
            $hint->draw;
        };
    };
    for my $w (grep { defined } $field, $list, $buttons) {
        $w->set_binding($scroll->($text_h > 1 ? $text_h - 1 : 1),    KEY_NPAGE()) unless $w == ($list || 0);
        $w->set_binding($scroll->($text_h > 1 ? 1 - $text_h : -1), KEY_PPAGE()) unless $w == ($list || 0);
    }
    if (!$field && !$list) {
        $buttons->set_binding($scroll->(1),  KEY_DOWN(), 'j');
        $buttons->set_binding($scroll->(-1), KEY_UP(),   'k');
    }
}
for my $w (grep { defined } $field, $list, $buttons) {
    $w->set_binding(sub { done(255) }, CUI_ESCAPE(), "\cC");
}

# A terminal too small for the box: Curses::UI says so on the screen and
# waits for Ctrl-C, then leaves with status 1, which here would be a "no":
# said here instead, and left as Esc leaves (as it is by finish, above,
# when the terminal is made that small later)
finish(255, undef, "cui.pl: the terminal is too small for the installer's questions\n")
    if $Curses::UI::screen_too_small;
$back->draw;
($field || $list || $buttons)->focus;
$box->modalfocus;
finish($status, $status == 0 ? $answer : undef);

# wrapped TEXT WIDTH: the text's lines, the longer ones broken at a space
sub wrapped {
    my ($t, $w) = @_;
    my @out;
    for my $line (split /\n/, $t, -1) {
        $line =~ s/\s+$//;
        while (length $line > $w) {
            my $cut = rindex($line, ' ', $w);
            $cut = $w if $cut <= 0;
            push @out, substr($line, 0, $cut);
            ($line = substr($line, $cut)) =~ s/^ +//;
        }
        push @out, $line;
    }
    pop @out while @out && $out[-1] eq '';
    return @out;
}

# shown: the lines of the text in view; hint: the line under a text that
# scrolls, which says where the rest of it is
sub shown {
    return join "\n", map { defined $_ ? $_ : '' } @lines[$top .. $top + $text_h - 1];
}

sub hint {
    my $below = $top + $text_h < @lines;
    return $below && $top ? '(more: Page Down and Page Up)'
        : $below          ? '(more: Page Down)'
        :                   '(the end: Page Up for what was before)';
}
