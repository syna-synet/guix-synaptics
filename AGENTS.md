I was given an SR200 (Rev C) and two repos which are cloned here, and
a pointer to
zephyr_srsdk_sr2xx/blob/main/boards/syna/astra_sr/sr257_rdk/doc/index.rst
as the starting point.  I'm trying to flash my SSR200 with Zephyr
RTOS.  I believe I will need a microSD, which I don't have right now,
but I expect there will be a lot of work before I get to that point.
My long term goal is to get this all packaged in GNU Guix, but as a
first pass, it may be fine to hack with whatever needs to happen, even
if that requires docker with Ubuntu.

Begin work going through the starting point.  My goal here is to make
a custom "profiler" image that can accept models and return profiling
metrics.  It will likely be paired with processes running on an attach
PC.  It might be possible to get a simple PoC without modifying the
base image on the board.

The host system you are building from is Guix (SR200 is an embedded
system).  If there is a binary tool you are missing, you run them
on-the-fly with e.g.:

$ nc
nc: command not found
$ guix shell netcat-openbsd -- nc
...

guile docs: ~/.guix-home/profile/share/info/guile.info*.gz
guix docs: ~/.config/guix/current/share/info/guix.info*.gz

Guix source can be found at ~/tmp/guix, though it might not be
up-to-date.

Never hack binaries into a guix build unless you are VERY EXPLICITLY
told to do so by the user.  The point of using Guix is to have
everything generated from source.  For foss builds for SL/SR, the user
should use guix channels: (guix-synaptics guix-zephyr guix), for
non-foss SL/SR: (synaptics-guix <-- i.e. nonguix-synaptics> nonguix
guix-synaptics guix-zephyr guix).  guix-synaptics should stay
completely libre.

Don't struggle to fix/count parens in scheme files you generate.
There is already a fix-all script for that at
~/.synaptics/guix/scheme-paren-check.scm

Eventually I will go back and ensure all the custom guix-zephyr,
guix-synaptics, and nonguix-synaptics all have commits signed with a
"synaptics" key and an appropriate introduction commit value.  Until
then, pass ‘--allow-untrusted-channels[=yes|no]’,
‘--allow-downgrades’, and/or ‘--disable-authentication’ (from
[[info:guix#Invoking guix pull][Invoking guix pull]]) as
necessary.


Keep working notes in ./CURRENT_STATE.md

packages you had trouble finding:
arm-none-eabi-gcc: use arm-none-eabi-toolchain instead.  You might even be able to use e.g.:
    guix shell --expression='((@ (gnu packages cross-base) cross-gcc) "arm-none-eabi")' -- arm-none-eabi-gcc --version
pyftdi: use pip and venv to get from pipy.  Be sure to use --system-site-packages to keep packages from a wrapping guix shell.
cmake: You said you needed <3.5.  I see version 3.31.10 cmake-minimal and cmake-minimal-cross.  Could those do the trick?

There are two things I'd like to be able to do easily: to profile a model from a machine with no SR200 plugged in (i.e. by sending the request to one with one plugged in), and to do so WITH an SR200 plugged in.  Focus on the latter, but work towards a solution that lends itself to automating the former.  It would be nice if I could send the model and have it run on dummy input.  I wonder if that can be determined from the model file itself, or if the requester would need to specify input shapes.

# Task 1 Pending

In a previous set of turns you (called the west agent) built an image
for SR2XX using the west build system.  They used repos
./srsdk-iot-sr22x and ./zephyr_srsdk_sr2xx to get there.  Explain what
these repos are and how/if they interoperate in my goal of building
and flashing a custom profiler image to my SR2XX.

cd guix-synaptics

There are two agents working on zephyr support.  One trying to build
things in guix via west, and one trying to do a more guixy solution
using guix-zephyr.

Spuuport the second agent.  They are hacking in a build using
../guix-zephyr that does NOT derive everything completely from source.
Begin working on packaging torq compiler/runtime cleanly from source.
Guix only has two ways to git clone a repo as part of a build: fully
recursive and not recursive at all.  Use non-recursive clones when
possible.  For builds that need source at a subdirectory, add a build
phase that copies an origin gexp from a subrepo to the appropriate
location in the build.

Some good resources:
guile docs: ~/.guix-home/profile/share/info/guile.info*.gz
guix docs: ~/.config/guix/current/share/info/guix.info*.gz

You can get the source of a package with "guix build -S <>"

See ../guix-zephyr/tools/scheme-paren-check.py for a tool to correct
paren mismatches.

Main build goal: https://github.com/synaptics-torq/torq-compiler.git
Core dependency: https://github.com/synaptics-torq/iree.git

Note that llvm-project is packaged multiple times in guix main.  There
should be some way to point iree to that, though you still may need to
package a specific commit of it.  Other subrepos likely need to be at
a specific path

In the main torq package variant, don't hack any binaries to "just
work".  In fact, delete any you find.  A notable case: I believe there
are cmodel binaries for the compiler/runtime in torq that are used for
tests to simulate the silicon.  Those should be avoided entirely, so
tests that require it should be disabled so the build can finish.
Lets make three torq variants: the main (foss) one as described above,
a proprietary one that builds from the source at
~/tmp/torq-hw-11-03-2026.tgz, and a third one that hacks in static
binaries.  Call these torq-foss (also called just torq),
torq-proprietary, and torq-hack (resp.).  Focus on torq-foss for now,
then torq-proprietary so we can run test suites.

Take note of scripts/checkout_submodules.sh to understand which git
submodules are necessary.

# Task 1 Done

I see there is still a source-tree.scm and
synaptics/synaptics/build-system.  I don't think those are needed.
Remove them.

# Task 2 Done

I'm confused by the nested "synaptics" directories.  In the main guix repo, there are top level paths like gnu/packages.scm that are imported like (use-modules (gnu packages)).  Here we have a top-level path like synaptics/synaptics/packages.scm that is imported like (use-modules (synaptics packages)).  I believe this is because the ./guix-channel sets directory to synaptics.  Get rid of this directory nesting to match the behavior of the main guix repo.  This repo is supposed to be nothing but Guix packages, so no need to seperate it so much.

# Task 3 Done

Looking at the torq-compiler package definition, why is
#:validate-runpath? set to #f?  I'm suspicious that normal runpath
validation should work, but unsure.

# Task 4 Done

I see you replace the unpack phase to make things writeable.  I
suspect this may have been necessary in some earlier test iteration,
but I'm skeptical that it is necessary now.  If it is, I suspect we
are covering up a bug instead of fixing it; there should be a clean
solution here (or point me to other examples of this in the guix
source for cmake builds).

If the only problem is that you need directories to be writeable, why
not just add a phase after unpack that chmods dirs to be writeable?
Do they all need to be writeable, or just the dirs that get copied in
like third_party/?.  If so, that functionality should come in from
synaptics/packages.scm (copy-sources alist).

# Task 5 Done

Are each of the source modules individually compileable/packageable?
If so, I want a more modular design.  Make each source into its own
package, and pull out the origin with package-origin when you
construct packages that require it.  I'm imagining some helper
function that takes an a-list of (path . package) and returns a
function (phase) that copies the package sources to the right paths.

What's with the source-tree-build-system?  We shouldn't need a new
build system.  Isn't everything cmake based?  If there isn't a clean
solution like that, then abandon packaging it at all

# Task 6 Done

Prune un-needed packages.  For torq, we should only include sources
that would get pulled in with scripts/checkout_submodules.sh in the
torq-compiler repo.

# Task 7 Done

reiterating: guix-synaptics should stay completely libre.  For
instance, synaptics/packages/torq-proprietary.scm is not free to the
end user.  Integrate anything non-libre from guix-synaptics to
synaptics-guix (i.e. nonguix-synaptics).

# Task 8 Done

The guix-zephyr agent has finished running final tests for their work.
They moved a bunch of functionality that is unlikely to be merged into
upstream guix-zephyr to a branch of guix-synaptics, worktree'd at
../../zephyr/guix-synaptics-zephyr.  Merge their work into your branch
and push.  Again, if there is anything non-libre, make sure it instead
ends up in synaptics-guix repo instead.

The zephyr agent had this to say:
 ⚠️ One thing the guix-synaptics agent must do before pushing: master (as merged at 20:11) is missing my 20:26–21:15 commits — e4ac204/3e05e24/2cb530a are required or synaptics-sr2xx-ws won't build from master. They need 074dc0c..zephyr synced first.  Flagged in all three note locations + their repo.

 Push state: guix-zephyr reduced master → syna-synet: done (previous turn). syna-synet/guix-synaptics: untouched, still empty, per your instruction. Notes updated: both worktrees' CURRENT_STATE.md, root breadcrumb, and the profiler repo breadcrumb.

# Task 9 Done

The profiler agent at ../../zephyr/profiler is done with its edits to
guix-synaptics.  Merge those into your main, test, and push.

# Task 10 Pending

Major cleanup tasks required.  guix-synaptics should just be a simple scheme repo with guix stuff only.  Anything specific to the profiler (except the guix package definitions) should be moved to the profiler repo at ../../zephyr/profiler.  That profiler will be publicly accessable in the future, but for now use an orgin that points to the local path here.

I already had the profiler project copy things from this repo into itself.  Finish cleaning up things here until only markdown, scheme, and text files remain (.gitignore is fine).  If there is something to be removed that is important for profiler, move it there.  If there is something else that seems important that is being removed, move it to another directory in ../ and note it to the user.
