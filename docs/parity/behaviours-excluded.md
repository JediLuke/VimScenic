# Behaviours intentionally excluded

[Back to the plan](README.md)

Behaviours from the independent inventory that the checkers placed under one of the exclusions listed in the plan, with the reason each gave.

| Behaviour | Reason | Ref |
|---|---|---|
| Script print with an embedded NUL shows it as ^@ on one line, and script errors carry an error code prefix. | Lua | P-0528 |
| The scripting language version is a permanent compatibility contract; faster-runtime extensions are optional and must be feature-detected, except the bit-operations module which is always present. | Lua | P-0530 |
| The embedded scripting language is Lua 5.1: lexical conventions, dynamic types, local and global variables, statements, expressions, closures and lexical scoping, error handling, metatables, environments, garbage collection and coroutines. | Lua | P-0538 |
| The stand-alone interpreter mode of the scripting language was removed; scripts run with the script-mode flag. | Lua | P-1455 |
| A script profiler can be started and stopped at runtime and writes its profile to a file. | Lua (LuaJIT profiler) | P-0531 |
| Experimental: remote clients can run script code while the editor is blocked waiting for input. | Lua (and msgpack-RPC clients); private function | P-1605 |
| Function-call conventions: missing arguments arrive as nil, extra arguments are silently dropped, and a single options table is the idiom for named ('keyword') parameters. | Lua (call conventions) | P-0534 |
| Nil-handling helpers: test for nil-or-null-sentinel, first non-nil argument, and a protected call that returns nil on error. | Lua (nil and null-sentinel helpers) | P-0578 |
| The script language has its own limited pattern matching (not regular expressions) and scripts can additionally use the editor's regex engine; only false and nil are falsy. | Lua (patterns, truthiness) | P-0535 |
| Requiring a missing module or one with a syntax error aborts the calling script unless the require is wrapped in a protected call. | Lua (pcall(require) idiom; 6.1 keeps loading after a script error) | P-0641 |
| An Ex command executes a chunk of script typed on the command line. | Lua (stand-in :elixir, 2.7) | P-0354 |
| A range of buffer lines can be executed as script code. | Lua (stand-in: :source on a range, 2.7) | P-0356 |
| Defined rules decide whether a script table crossing the bridge becomes a list, a dictionary or a float, with markers to force the choice. | Lua (table conversion rules) | P-0630 |
| A distinct null sentinel represents RPC nil / the legacy null value inside script containers, because the language's own nil cannot be stored in a list or dictionary. | Lua (vim.NIL sentinel) | P-0633 |
| A set of pure string/key functions may be called from fast event-loop callbacks. | Lua and Vimscript as languages (their fast-callback restriction; 6.3 makes the API callable from any process) | P-1577 |
| One embedded language can evaluate an expression in the other and get the converted result. | Lua and Vimscript bridge (luaeval) | P-0567 |
| The legacy expression language can evaluate a script expression and get its value back, passing one argument in. | Lua and Vimscript bridge (luaeval) | P-0629 |
| All values crossing between the script language and the legacy language are copied (marshalled); there are no shared references. | Lua and Vimscript bridge (marshalling) | P-0634 |
| Functions of the second embedded language can be called from any expression context of the first. | Lua and Vimscript bridge (v:lua) | P-0564 |
| The scripting language ships a standard library: basic functions, coroutine manipulation, a module system, string manipulation with patterns, table manipulation, math, file I/O, operating-system facilities and a debug library. | Lua standard library | P-0539 |
| A PEG (parsing expression grammar) pattern library is bundled for scripts: patterns are first-class values combined with operators into grammars, with a rich set of captures. | Lua standard library (lpeg; 6.7 states no PEG library is provided) | P-0755 |
| Scripts have direct access to the editor's event loop and its handle/request model: every async resource is a handle that can be closed, referenced or unreferenced, and queried for activity. | Lua standard library (luv handle/request model; OTP stands in, 6.7) | P-0698 |
| The script standard library is one always-loaded global module with sub-modules, introspectable at runtime, with a naming rule for private members. | Lua standard library (the vim module; scripts get the API imported, 2.7) | P-0536 |
| A regex-like textual syntax compiles to PEG patterns, with find, match and global-substitute helpers on strings. | Lua standard library (vim.re on lpeg) | P-0756 |
| Alternative build system and a build without the terminfo library. | Neovim's own build system: not a user-visible capability | P-0033 |
| Bundled omni completion for HTML/XHTML, CSS, JavaScript, PHP, Ruby, SQL and Lua is context-aware. | Neovim's per-language runtime files (HTML, CSS, PHP, Ruby, SQL are not supported languages; the JavaScript and Lua residue is noted at E-0313) | E-0314 |
| The runtime ships compiler plugins for many tools, each tunable through b:/g: variables. | Neovim's per-language runtime files (compiler definitions; VimScenic ships its own for supported languages, 5.7) | E-1117 |
| XML omni completion is driven by dialect data files in autoload/xml, selected with :XMLns and :XMLent. | Neovim's per-language runtime files (the XML file-type plugin with its :XMLns / :XMLent commands) | E-0316 |
| Global variables let users switch off the mappings and stylistic settings of filetype plugins. | Neovim's per-language runtime files (their settings) | E-1791 |
| Spell file lookup falls back to other encodings. | Vim binary formats (.spl file naming by encoding) | E-1277 |
| Spell files are validated when loaded and rejected with specific errors when malformed or of the wrong version. | Vim binary formats (.spl validation errors) | E-1280 |
| A .sug file next to the .spl file is used to give better (sound-alike) suggestions and is loaded lazily. | Vim binary formats (.sug companion of .spl) | E-1279 |
| When the affix file defines sound folding, :mkspell also writes a .sug file unless NOSUGFILE is given. | Vim binary formats (.sug file written beside the .spl) | E-1337 |
| Swap files have a recognizable on-disk signature. | Vim binary formats (.swp signature; 5.2 only recognises it) | E-0927 |
| The ShaDa file format is a concatenation of MessagePack entries of (type, timestamp, length, data). | Vim binary formats (ShaDa MessagePack layout; 5.4 uses its own format) | E-0994 |
| A 'spelllang' entry may be the name of a .spl file given as-is. | Vim binary formats (a 'spelllang' entry naming a .spl file) | E-1278 |
| All spell files used together for one encoding must define the same word characters. | Vim binary formats (word-character table stored in the .spl; only arises for 8-bit encodings) | E-1312 |
| The options table passed when opening a channel is handed back to its callbacks as their context, so callers can attach their own data. | Vimscript (dictionary functions, self, Partial) | P-0867 |
| Parse an expression into an abstract syntax tree without evaluating it, optionally with highlight spans for each token. | Vimscript (expression parser) | P-0350 |
| Evaluate an expression string and call a named function (or a method on a dictionary object) with an argument list, returning the result as API data. | Vimscript (nvim_eval/nvim_call_function adapted to Elixir, 6.3) | P-0349 |
| A script can get the current script call stack. | Vimscript (script call stack; Elixir has its own stack traces) | P-0362 |
| 'maxfuncdepth' limits how deeply user function calls and callbacks may nest, which catches endless recursion. | Vimscript as a language | E-1628 |
| A script is a file of Ex commands executed in order, with variables, assignment, loops and conditionals. | Vimscript as a language | E-1772 |
| Number literals may be decimal, hexadecimal (0x), octal (0o or a leading zero) or binary (0b), and :echo always prints decimal. | Vimscript as a language | E-1773 |
| Variables are dynamically typed and live in scopes selected by a prefix: global (g:), script-local (s:), buffer (b:), window (w:), predefined (v:), function argument (a:) and function-local. | Vimscript as a language | E-1774 |
| Strings are converted to numbers automatically where a number is expected, and any non-zero number is true. | Vimscript as a language | E-1775 |
| String constants come in two forms: double-quoted with backslash escapes and key notation, and single-quoted taken literally. | Vimscript as a language | E-1776 |
| Expressions can read environment variables ($NAME), options (&name) and registers (@r), and combine values with arithmetic, concatenation and a conditional operator. | Vimscript as a language | E-1777 |
| Comparison operators work on numbers and strings, include pattern match =~ and !~, and string comparisons follow 'ignorecase' unless a # or ? suffix forces the case rule. | Vimscript as a language | E-1778 |
| Users define functions with :function ... :endfunction; names start with a capital letter, arguments are read as a:name and other variables are local. | Vimscript as a language | E-1781 |
| Composite values: ordered Lists, key-value Dictionaries, and function references, with :for iteration and dictionary functions that receive the dictionary as 'self'. | Vimscript as a language | E-1784 |
| Errors inside :try ... :endtry become catchable exceptions identified by their stable error number, and :finally always runs. | Vimscript as a language | E-1785 |
| Script-local items (s: variables and s: functions) belong to one script file, persist for the whole session and are reused when the same script is sourced again. | Vimscript as a language | E-1787 |
| Plain script files are always the classic script version; there is one script dialect. | Vimscript as a language | P-0023 |
| Printing and stringifying nested or recursive containers. | Vimscript as a language | P-0524 |
| Every container and function value has a stable identity string. | Vimscript as a language | P-0526 |
| Legacy variable aliases without the v: prefix are not recognised. | Vimscript as a language | P-0527 |
| The scripting layer has seven value types (Number, Float, String, Funcref, List, Dictionary, Blob) and no static typing. | Vimscript as a language | P-0540 |
| Numbers and strings convert into each other automatically and conditions use number-based truthiness. | Vimscript as a language | P-0541 |
| Function references are first-class values that can be stored, compared, passed as callbacks, and partially applied to a dictionary and/or leading arguments. | Vimscript as a language | P-0542 |
| Lists: ordered, mutable, heterogeneous sequences with zero-based and negative indexing, inclusive slices, concatenation, destructuring and in-place modification. | Vimscript as a language | P-0543 |
| Lists, dictionaries and blobs have reference semantics: assignment aliases, copies are explicit, and identity is testable separately from equality. | Vimscript as a language | P-0544 |
| Dictionaries: unordered string-keyed maps with bracket and dotted access, a quote-free literal form, and in-place add/remove/merge. | Vimscript as a language | P-0545 |
| Dictionary functions act as methods: a function invoked through a dictionary entry receives that dictionary as 'self', and functions can be defined anonymously straight into an entry. | Vimscript as a language | P-0546 |
| Blobs: a binary byte-sequence value for reading files as bytes and sending binary data over channels. | Vimscript as a language | P-0547 |
| Expression grammar with nine precedence levels: ternary and falsy-coalescing, logical or/and with short-circuit, comparison, additive/concatenation, multiplicative, unary, postfix (index, slice, member, call, method) and primaries. | Vimscript as a language | P-0548 |
| Comparison and regex-match operators come in three case variants so scripts can be independent of the user's 'ignorecase' setting. | Vimscript as a language | P-0549 |
| Integer and float arithmetic with defined results for division by zero, and string concatenation as a separate operator. | Vimscript as a language | P-0550 |
| Strings are indexed and sliced by byte, not by character, with forgiving out-of-range behaviour. | Vimscript as a language | P-0551 |
| Method-call syntax lets any value be piped through a chain of functions, including inline lambdas. | Vimscript as a language | P-0552 |
| Numeric literals in decimal, hexadecimal, octal and binary, and locale-independent floating-point literals. | Vimscript as a language | P-0553 |
| Interpolated strings embed expressions inside a string literal. | Vimscript as a language | P-0555 |
| Lambda expressions create anonymous callback functions that close over the variables and arguments of the enclosing function. | Vimscript as a language | P-0557 |
| Variable and function names can be computed at run time from expressions embedded in the name. | Vimscript as a language | P-0558 |
| Distinct true, false and null values exist for data interchange, and type tags exist for run-time type tests. | Vimscript as a language | P-0563 |
| Dynamic evaluation and first-class function references with pre-bound arguments (partials). | Vimscript as a language | P-0566 |
| Callbacks given to collection transforms receive the current item through predefined variables when written as a string expression. | Vimscript as a language | P-0682 |
| A command calls a function for its side effects, with a configurable recursion limit. | Vimscript as a language (:call of user functions, 'maxfuncdepth'; :call with an Elixir expression is 2.7) | P-0343 |
| Variables can be declared constant or locked and unlocked to a chosen depth, protecting configuration and shared tables from modification. | Vimscript as a language (:const, :lockvar) | P-0292 |
| A function can schedule cleanup calls that run when it exits, whether it returns normally or aborts on an error. | Vimscript as a language (:defer) | P-0344 |
| Functions can be deleted, and anonymous ones are garbage-collected. | Vimscript as a language (:delfunction) | P-0345 |
| :finish stops sourcing the rest of a script, which together with a g:loaded_{name} variable forms the standard plugin load guard; plugins also save, reset and restore 'cpoptions'. | Vimscript as a language (:finish, load guards) | E-1788 |
| A function chooses whether to stop at the first failing command or keep going. | Vimscript as a language (:function abort) | P-0339 |
| The user can list defined functions, view a function's source with line numbers, search functions by name pattern, and see where a function was defined. | Vimscript as a language (:function listing) | P-0346 |
| A line range before :call either is handed to the function once (a:firstline, a:lastline) or makes the function run once per line with the cursor on that line. | Vimscript as a language (:function range, a:firstline) | E-1782 |
| A function can be applied to a line range, either handling the range itself or being invoked once per line. | Vimscript as a language (:function range; :exdo stands in, 2.7) | P-0338 |
| Users and plugins define named functions that are callable like built-ins from expressions, commands, mappings and callbacks. | Vimscript as a language (:function) | P-0335 |
| Heredoc assignment stores a block of literal text lines in a list, with optional indentation stripping and expression interpolation. | Vimscript as a language (:let heredoc) | P-0289 |
| The user can list every variable, the variables of one scope, or the value of named variables. | Vimscript as a language (:let listing) | P-0290 |
| Assignment command with compound operators, list item/slice targets and destructuring. | Vimscript as a language (:let) | P-0288 |
| Returning values from functions. | Vimscript as a language (:return) | P-0342 |
| A script file can declare its own character encoding and is converted while being read. | Vimscript as a language (:scriptencoding, per ex-commands.md) | P-0651 |
| Variables, list items, list ranges and dictionary entries can be deleted explicitly. | Vimscript as a language (:unlet) | P-0291 |
| Calling an undefined function fires the FuncUndefined event with the function name as the pattern, so a script can load its implementation on demand. | Vimscript as a language (FuncUndefined row excluded in events.md) | E-1792 |
| An event fires when an undefined function is called, letting a script define it just in time. | Vimscript as a language (FuncUndefined, per events.md) | P-0657 |
| Functions and variables with a path-like name are loaded lazily from the runtime path the first time they are used. | Vimscript as a language (autoload functions; Elixir modules load on first use, 6.1) | P-0656 |
| msgpack utilities: helper functions for working with MessagePack values that the core cannot represent natively (64-bit integers, binary vs text strings, extension types, maps with non-string keys). | Vimscript as a language (autoload helper library for msgpack values; msgpack-RPC) | P-1425 |
| Autoload: using an undefined function or variable named {name}#{item} sources autoload/{name}.vim from 'runtimepath' on first use. | Vimscript as a language (autoload; Elixir modules load on first use, 6.1) | E-1793 |
| A large library of built-in functions, callable with :call or inside expressions, gives scripts access to editor state. | Vimscript as a language (built-in functions; editor functions become API, 6.3) | E-1780 |
| Named functions can be closures over the enclosing function's variables. | Vimscript as a language (closures) | P-0340 |
| Function parameters: named, variadic and optional with default expressions. | Vimscript as a language (function parameters) | P-0337 |
| Library family (summary): value identity, variable locking and garbage collection. | Vimscript as a language (identity, locking, garbage collection) | P-0611 |
| -D enters debugging mode when the first command from a script is executed. | Vimscript as a language (its debugger; 8.1 names -D as excluded) | E-0950 |
| Function-local variables and read-only argument variables, with an explicit prefix to dodge reserved names. | Vimscript as a language (l: and a: scopes) | P-0285 |
| Msgpack values that have no native script type are represented by tagged special dictionaries. | Vimscript as a language (msgpack special dictionaries) | P-0565 |
| Numeric limits of the scripting layer are exposed as constants. | Vimscript as a language (number limits of the scripting layer) | P-0308 |
| Script-local variables private to one script file, visible to everything that script defines and persistent for the session. | Vimscript as a language (s: scope; each script has its own binding, 2.7) | P-0286 |
| 'diffexpr' and 'patchexpr' are evaluated in the context of the script that set them. | Vimscript as a language (s:/&lt;SID> script-local scoping of the expression) | E-1234 |
| "&lt;SID>" in a mapping, menu or command makes a script-local name by expanding to &lt;SNR>{script-number}_. | Vimscript as a language (script-local &lt;SID>/&lt;SNR> names) | E-0578 |
| Script-private functions that are still reachable from mappings through a script-ID prefix. | Vimscript as a language (script-local functions, &lt;SID>) | P-0336 |
| Library (platform and test helpers): Windows OS version string, and an immediate garbage collection for tests. | Vimscript built-in functions | P-0625 |
| Built-in test assertions record failures in a global list instead of throwing. | Vimscript built-in functions (assert_*) | P-0677 |
| Built-in assertions accumulate failures in a list that test scripts inspect and reset. | Vimscript built-in functions (assert_*; ExUnit is Elixir's) | P-0676 |
| Assertions about editor behaviour: a command must fail with a given error, or must (or must not) ring the bell. | Vimscript built-in functions (assert_fails, assert_beeps) | P-0678 |
| A subset of built-in functions is marked safe to call from 'fast' callbacks that run outside the main loop. | Vimscript built-in functions (fast-context marking) | P-0568 |
| A subset of built-in functions is marked safe to call from 'fast' contexts (low-level event-loop callbacks) where most editor functions are forbidden. | Vimscript built-in functions (fast-context marking) | P-0571 |
| msgpack parsing returns strings (or blobs when NUL is embedded) for all string-like types. | Vimscript built-in functions (msgpackparse) | P-1751 |
| Cleanup code is guaranteed to run however a block is left: normally, by error, by throw, by interrupt, or by break/continue/return/finish. | Vimscript control flow (:finally) | P-0661 |
| A script can stop its own sourcing early. | Vimscript control flow (:finish, per ex-commands.md) | P-0653 |
| Conditional execution of commands. | Vimscript control flow (:if) | P-0559 |
| User exceptions are plain strings, so hierarchies and parameters are a naming convention; the 'Vim' prefix is reserved for editor errors. | Vimscript control flow (:throw naming conventions) | P-0667 |
| Inside a try block every editor error becomes a catchable exception whose value names the failing command and the error number. | Vimscript control flow (:try); Elixir errors carry the E number per 6.3 | P-0659 |
| Structured exception handling: try blocks with pattern-matched catch clauses and a finally clause, and user-thrown exceptions. | Vimscript control flow (:try/:catch/:finally/:throw) | P-0658 |
| Loops over a condition or over the items of a list, the bytes of a blob or the characters of a string, with break and continue. | Vimscript control flow (:while, :for) | P-0560 |
| A user interrupt (CTRL-C) is delivered to scripts as a catchable exception. | Vimscript control flow (Vim:Interrupt in :try); interrupts are 0.6 | P-0660 |
| Without an active try, an error does not stop a script: execution continues, so error behaviour depends on whether a try block is active anywhere up the call chain. | Vimscript control flow (error continuation rules) | P-0666 |
| Defined rules for which message becomes the exception when one command produces several errors, and for syntax errors in the handling commands themselves. | Vimscript control flow (exception message rules) | P-0668 |
| Exceptions propagate dynamically through function calls, sourced scripts and autocommand invocations to the nearest enclosing try. | Vimscript control flow (exception propagation) | P-0662 |
| A handler can read the caught exception's value, where it was thrown, and its stack trace. | Vimscript control flow (v:exception, v:throwpoint) | P-0663 |
| An interactive debug mode steps through sourced scripts and user functions command by command. | Vimscript debugger | P-0670 |
| Debugger stepping and call-stack commands. | Vimscript debugger | P-0671 |
| Breakpoints on functions, script files, the current line, and on value changes of an expression. | Vimscript debugger | P-0672 |
| Debugger commands can be fed from queued input instead of the keyboard, for automated tests. | Vimscript debugger | P-0673 |
| Exception flow can be traced: the editor reports when an exception is thrown, caught, discarded or finished. | Vimscript debugger (exception tracing) | P-0669 |
| The bundled less.sh / less.vim scripts run the editor as a pager with less-like key mappings. | Vimscript macros shipped with Neovim | E-0667 |
| The bundled script spell/cleanadd.vim removes the comment lines that zw leaves in .add files. | Vimscript macros shipped with Neovim | E-1281 |
| Execution time of selected functions and script files can be profiled and written to a log file. | Vimscript profiler | P-0674 |
| The profile report gives per-function totals and per-line hit counts and times. | Vimscript profiler | P-0675 |
| The editor can be built as a WebAssembly binary that runs in a web browser (experimental). | WebAssembly | P-0032 |
| WebAssembly-compiled parsers can be loaded when the editor is built with the wasm runtime. | WebAssembly | P-1197 |
| 'completeslash' overrides 'shellslash' for path completion on MS-Windows. | Windows-only behaviour ('completeslash' keeps its options.md row, 7.4) | E-1537 |
| On MS-Windows 'shellslash' makes expanded file names use forward slashes. | Windows-only behaviour ('shellslash' keeps its options.md row, 2.8) | E-1649 |
| On MS-Windows, files on read-only network shares are detected and marked read-only. | Windows-only behaviour (deferred) | E-0882 |
| On MS-Windows a backslash before an ordinary file-name character in a file-name option is kept, and a value starting with two backslashes keeps its UNC prefix. | Windows-only behaviour (deferred) | E-1469 |
| Platform-specific job behaviour on Windows: argument quoting and overlapped stdio. | Windows-only behaviour (deferred) | P-0857 |
| On Windows the terminal uses the system pseudo-console, or a newer bundled one if its DLL sits next to the executable. | Windows-only behaviour (deferred) | P-0911 |
| Security: on Windows the current directory is not searched for external executables. | Windows-only behaviour (deferred) | P-1590 |
| CTRL-W ge detaches the current window as an external (top-level) window. | detached top-level windows: VimScenic is one window for now | E-0688 |
| On MS-Windows the file browse dialog's type filters are configurable. | file dialogs (:browse) | E-0893 |
| The delimiters of a region can be highlighted with a different group than its body. | full :syntax language | P-0218 |
| Rules control whether nested items may push a containing region's end further out. | full :syntax language | P-0219 |
| When several syntax items could match, a fixed priority order decides. | full :syntax language | P-0220 |
| Case sensitivity of syntax items is switchable part-way through a definition. | full :syntax language | P-0221 |
| A syntax can have its own definition of keyword characters, separate from the buffer's. | full :syntax language | P-0222 |
| How a line's syntax fold level is computed is selectable. | full :syntax language | P-0225 |
| A mode switch makes all subsequently defined syntax items concealable without repeating the flag. | full :syntax language | P-0227 |
| Items can be restricted to appear only inside other items, and containers list what may appear inside them. | full :syntax language | P-0228 |
| An item can inject itself into existing containers without editing their definitions. | full :syntax language | P-0229 |
| Sequencing: an item can name the groups that should be tried immediately after it ends, optionally skipping white space, line ends or empty lines. | full :syntax language | P-0230 |
| Transparent items take the highlighting of whatever contains them, serving purely as structure. | full :syntax language | P-0231 |
| A region can be required to start and end within one line. | full :syntax language | P-0232 |
| Items can be flagged as display-only so they are skipped when the engine is only computing state for off-screen text. | full :syntax language | P-0233 |
| Which optional arguments apply depends on the item kind. | full :syntax language | P-0234 |
| Syntax patterns use the editor's regex dialect in a fixed, portable mode and are delimited by any character. | full :syntax language | P-0235 |
| Offsets after a pattern shift where the match, the highlighting or the region body begins and ends relative to the matched text. | full :syntax language | P-0236 |
| Multi-line patterns are supported with documented restrictions. | full :syntax language | P-0237 |
| A region's end and skip patterns can refer to text captured by its start pattern (needed for here-documents and similar). | full :syntax language | P-0238 |
| Named clusters group syntax groups so containment lists can be shared and extended later. | full :syntax language | P-0239 |
| Match items highlight text matching one regular expression, which may span lines. | full :syntax language (4.7 keeps single-line matches only) | P-0216 |
| Syntax definitions for the current buffer can be cleared entirely, per group or per cluster. | full :syntax language (:syntax clear) | P-0248 |
| The current buffer's syntax definition can be listed, whole or per group or cluster. | full :syntax language (:syntax list) | P-0247 |
| Sync from file start: always-correct highlighting at the cost of parsing everything above the window once. | full :syntax language (:syntax sync fromstart is accepted, 4.7) | P-0243 |
| A built-in profiler reports how much time each syntax pattern costs. | full :syntax language (:syntime profiles regex syntax patterns) | P-0249 |
| Syntax items can be marked concealable so their text is hidden or replaced by a single character on screen. | full :syntax language (conceal comes from decorations and the syntax tree, 4.3) | P-0226 |
| One language's syntax can be embedded inside regions of another (e.g. script blocks, here-docs, documentation comments). | full :syntax language (embedded languages are injections, 7.1) | P-0240 |
| Region items highlight from a start pattern to an end pattern, across lines, with an optional skip pattern that hides false ends. | full :syntax language (regions) | P-0217 |
| The syntax definition tells the spell checker which text to check. | full :syntax language (spell regions come from @spell captures, 7.7) | P-0223 |
| Highlighting can begin at any line of a large file because the syntax declares how to synchronise the parser state. | full :syntax language (sync) | P-0242 |
| Sync by line count and bounded look-back. | full :syntax language (sync) | P-0244 |
| Built-in sync method that detects whether the window starts inside a C-style comment. | full :syntax language (sync) | P-0245 |
| Custom sync patterns: a separate set of items searched backwards from the window to decide which group is active. | full :syntax language (sync) | P-0246 |
| Syntax items can define folds, so code structure folds follow the highlighting grammar. | full :syntax language (syntax folds come from the syntax tree, 4.4) | P-0224 |
| Script values can be packed to and unpacked from MessagePack byte strings (the RPC wire format). | msgpack-RPC (6.7 substitutes Erlang's term format for the MessagePack codec) | P-0591 |
| External programs control the editor over MessagePack-RPC: they can call any API function, subscribe to events, and receive calls made by the editor. | msgpack-RPC (JSON-RPC socket stands in, 6.9) | P-0034 |
| Library: encode values to MessagePack and decode MessagePack bytes back to values (the doc's example decodes the shada file). | msgpack-RPC (MessagePack codec; 6.7 substitutes Erlang's term format) | P-0624 |
| The API has a small fixed type system: Nil, Boolean, 64-bit Integer, Float, String, Array, Dict, Object. | msgpack-RPC (wire type system; the API uses Elixir terms, 6.3) | P-0036 |
| RPC uses a binary serialisation rather than JSON; the embedded scripting language is small, fast and frozen. | msgpack-RPC and Lua | P-0004 |
| Deprecated names keep working as aliases until removal, documented per release. | names Neovim has deprecated in its API | P-0025 |
| Deprecated in 0.13: set-height/width API, top-level URI helpers, on-yank highlight, small functional helpers, script RPC functions, echo-space variable. | names Neovim has deprecated in its API | P-0026 |
| Deprecated in 0.12: per-line decoration callback, window-local syntax, float option of diagnostic jump, older LSP management functions, the press-enter prompt. | names Neovim has deprecated in its API | P-0027 |
| Deprecated in 0.11 and 0.10: write-to-message API calls, subscribe/unsubscribe, add-highlight, per-scope option getters/setters, atomic call, diagnostic goto functions, handler configuration wrapper, terminal-open function. | names Neovim has deprecated in its API | P-0028 |
| Deprecated ways to reach the server address and a terminal's job. | names Neovim has deprecated in its API | P-0031 |
| netrw (legacy, opt-in): files on other machines are edited transparently by URL; reads, writes and sourcing go through external transfer programs. | netrw | P-1415 |
| netrw (legacy, opt-in): a file-manager style directory browser for local and remote directories, opened in the current window, a split, a tab or a toggled side panel. | netrw | P-1416 |
| netrw (legacy, opt-in): file operations from the browser: create, delete, rename, change permissions, and batch operations on marked files. | netrw | P-1417 |
| File-editing commands and gf accept URLs: the file is fetched with an external program and a local copy is edited (netrw plugin). | netrw (ftp/scp/rcp read-write; read-only http(s) fetch is kept in 7.9) | E-1748 |
| API contract allows a function to start returning a value. | not a user-visible capability (API compatibility policy) | P-1597 |
| On Windows the trust database stores paths with forward slashes. | not a user-visible capability (Windows-only storage detail of the trust file) | P-1462 |
| Runtime directory lookup no longer checks version-specific directories; Windows root-relative paths are absolute. | not a user-visible capability (a legacy $VIM lookup removed; Windows-only path rule) | P-1701 |
| Removed in 0.10: vimball, legacy injection queries, some message-shortening flags, :behave. | not a user-visible capability (features removed in 0.10; the tables follow 0.13, which has none of them) | P-1782 |
| LSP file watching shares identical registrations and one native watcher per directory. | not a user-visible capability (internal performance of file watching and token requests) | P-1554 |
| Adding a package updates the module search cache in place. | not a user-visible capability (internal performance) | P-1702 |
| old-zip (opt-in legacy plugin): browse a zip archive, edit a member and write it back into the archive, and extract members. | old-zip | P-1394 |
| 'pyxversion' is fixed at 3 because only Python 3 is supported by the pyx commands and functions. | other-language hosts | E-1620 |
| A script can evaluate an expression in an external language host (Python, Perl, Ruby) and get the result converted to native data. | other-language hosts | P-0997 |
| Python 3 host: runs Python remote plugins and the legacy embedded-Python commands through an external interpreter with a client module. | other-language hosts | P-0999 |
| The Python host is located automatically even when an unrelated virtual environment is active. | other-language hosts | P-1000 |
| Ruby host: runs Ruby remote plugins and the legacy embedded-Ruby interface through an external host program. | other-language hosts | P-1001 |
| Perl host: runs Perl remote plugins and the legacy embedded-Perl interface on Unix. | other-language hosts | P-1002 |
| Node.js host: runs JavaScript remote plugins through an external host package. | other-language hosts | P-1003 |
| Node.js remote plugins can run under bun. | other-language hosts (Node provider) | P-1556 |
| Python provider is found without configuration when installed as a tool. | other-language hosts (Python provider) | P-1678 |
| Some features are delegated to external 'provider' programs; using one that is missing is a specific error pointing at the health check. | other-language hosts (providers) | P-0998 |
| External plugins run in separate processes and talk to the editor over RPC. | other-language hosts / remote plugins | P-0003 |
| Some filetype plugins choose a language dialect from variables or from directives in the file. | per-language runtime files for languages VimScenic does not ship | P-1285 |
| changelog: commands and keys add a new ChangeLog entry with the right date, user and file prefix, creating or reusing the day's entry. | per-language runtime files for languages VimScenic does not ship | P-1286 |
| mail: message buffers get mail-friendly settings and a key that quotes text. | per-language runtime files for languages VimScenic does not ship | P-1289 |
| python: PEP 8 indentation settings and omni-completion of names defined in the buffer. | per-language runtime files for languages VimScenic does not ship | P-1291 |
| rust: commands format the buffer with rustfmt (optionally on every save), run cargo sub-commands, and run, expand or test the current file. | per-language runtime files for languages VimScenic does not ship | P-1292 |
| sql: per-buffer switching between vendor dialects, block and object navigation keys, and keyword completion driven by the syntax definitions. | per-language runtime files for languages VimScenic does not ship | P-1294 |
| java: a format expression for the format operator strips the common leading whitespace from Markdown documentation comments. | per-language runtime files for languages VimScenic does not ship | P-1296 |
| vim / zimbu / rust: section-jump keys are redefined to move between function starts and ends, and (for Vim script) between comments. | per-language runtime files for languages VimScenic does not ship | P-1297 |
| pdf and gprof: tag-jump keys are repurposed to follow internal references in non-source files. | per-language runtime files for languages VimScenic does not ship | P-1298 |
| Mixed-language R documents (R Markdown, Rnoweb, R reStructuredText) switch their format expression depending on which language the cursor is in. | per-language runtime files for languages VimScenic does not ship | P-1299 |
| ada: a full language mode with omni-completion from a tags database, compiler integration and its own commands and menus. | per-language runtime files for languages VimScenic does not ship | P-1300 |
| powershell: the keyword-lookup key shows the cmdlet's help, and a compiler definition runs the script through PowerShell. | per-language runtime files for languages VimScenic does not ship | P-1301 |
| beancount: omni-completion of account names and a command that aligns amounts on the decimal point. | per-language runtime files for languages VimScenic does not ship | P-1302 |
| typst and hare: filetype plugins that set conceal level or highlight whitespace errors as part of the language mode. | per-language runtime files for languages VimScenic does not ship | P-1303 |
| python indent: amounts for open parentheses, nested parentheses and continuation lines are expressions, and the backwards paren search is time-limited. | per-language runtime files for languages VimScenic does not ship | P-1324 |
| php indent: a set of switches for comment formatting, brace placement, case/default indentation, chained-call alignment and parameter indentation; it depends on PHP syntax highlighting being active. | per-language runtime files for languages VimScenic does not ship | P-1326 |
| fortran indent: block constructs are indented, loops and program units only on request, and fixed-form source keeps its left-margin rules. | per-language runtime files for languages VimScenic does not ship | P-1327 |
| vhdl indent: port/generic maps and multi-line assignments are column-aligned, and full-line comments align with the previous comment, which requires indenting twice. | per-language runtime files for languages VimScenic does not ship | P-1328 |
| rpm spec ftplugin: one key adds a correctly dated entry to the %changelog section of an RPM spec file. | per-language runtime files for languages VimScenic does not ship | P-1426 |
| Private/experimental hooks exist for tests and internals: statistics, inspecting one screen cell, identity functions, glyph-cache reset, restart-on-crash, command-line-window registration. | private API functions | P-0055 |
| Experimental: a namespace can be scoped to a set of windows so its decorations only show there. | private API functions | P-0129 |
| A superset language builds on another language's syntax by sourcing it at top level. | regex syntax files | P-0241 |
| The distribution ships syntax definitions for a large number of languages, many with documented user options. | regex syntax files | P-0254 |
| Shipped syntaxes highlight embedded languages inside a host language, and expose switches and extension points for it. | regex syntax files | P-0255 |
| Many shipped syntaxes offer opt-in syntax-based folding controlled by variables. | regex syntax files | P-0256 |
| Per-language variables tune how far back highlighting synchronises, trading accuracy for redraw speed. | regex syntax files | P-0257 |
| Several shipped syntaxes use concealment for prettier rendering and let the user turn it off. | regex syntax files | P-0258 |
| Shipped syntaxes flag likely errors (unbalanced brackets, trailing white space) and let the user suppress the checks. | regex syntax files | P-0259 |
| Shipped syntaxes control spell checking by zone (comments, strings, verbatim text). | regex syntax files | P-0260 |
| Shell syntax adapts to the dialect in use, detected from file name and shebang with a user-set default. | regex syntax files | P-0261 |
| Users extend a shipped syntax through its published clusters and groups rather than by editing it. | regex syntax files | P-0262 |
| Markup syntaxes render text styles in the buffer: bold, italic, underline, headings and links are shown with matching attributes. | regex syntax files | P-0263 |
| A documentation-comment syntax can be overlaid on several host languages. | regex syntax files | P-0264 |
| Language feature levels and vendor extensions are selectable per syntax. | regex syntax files | P-0265 |
| The syntax for a filetype is the file syntax/{filetype}.vim found in 'runtimepath'; a file of the same name in an after/syntax directory adds items to it. | regex syntax files (6.1 keeps a syntax/ directory for VimScenic's own) | E-1808 |
| Each buffer records the name of the syntax that was loaded, and the first syntax file found wins. | regex syntax files (b:current_syntax loading protocol) | P-0211 |
| Syntax highlighting is computed starting near the displayed text rather than from the top of the file, so colours can be wrong after scrolling backwards. | regex syntax files (lexers and syntax trees replace syncing) | E-1723 |
| g:diff_translations set to zero turns off the localised patterns of the 'diff' filetype syntax to speed it up. | regex syntax files (tuning variable of the 'diff' syntax file) | E-1238 |
| syntaxcomplete#Complete offers the keywords known to the current syntax highlighting as omni completion for any filetype. | regex syntax files / full :syntax language (syntaxcomplete reads the keyword groups of the excluded syntax files) | E-0315 |
| Syntax items nest: 'contained' items appear only inside items that list them with contains=, a region may contain itself, and 'keepend' stops a contained item from running past the container's end. | regex syntax files and the full :syntax language | E-1802 |
| nextgroup= names the items that may directly follow a match, with skipwhite, skipnl and skipempty allowing blanks, a line break or empty lines in between. | regex syntax files and the full :syntax language | E-1803 |
| Region and match arguments refine what is highlighted: matchgroup for the start/end text, transparent, pattern offsets, oneline and excludenl. | regex syntax files and the full :syntax language | E-1804 |
| Syntax clusters name a set of groups that can be used wherever a group list is accepted, as @name. | regex syntax files and the full :syntax language | E-1805 |
| A syntax file can load another: ':runtime! syntax/{name}.vim' pulls its items in directly, and ':syntax include @Cluster {file}' loads them into a cluster for use inside a region. | regex syntax files and the full :syntax language | E-1806 |
| Because highlighting starts in the middle of a file, ':syntax sync' tells the editor how to find a known state before the first displayed line. | regex syntax files and the full :syntax language | E-1807 |
| :syntax with no arguments lists the defined syntax items with their colours, ':syntax list {group}' one group or @cluster, ':syntax clear' removes all definitions, and ':syntax case match\|ignore' sets case sensitivity for the definitions that follow. | regex syntax files and the full :syntax language (4.7 keeps a reduced form) | E-1798 |
| :syntax match highlights text matching a search pattern, and :syntax region highlights from a start pattern to an end pattern with an optional skip pattern. | regex syntax files and the full :syntax language (4.7 keeps keyword lists and single-line matches) | E-1801 |
| Several UIs can be attached at once and share one screen. | remote UIs | P-0929 |
| A UI declares options when attaching and may change them later: colour format, which widgets it draws itself, and facts about its terminal. | remote UIs | P-0930 |
| UI capabilities are negotiated across all attached UIs. | remote UIs | P-0931 |
| A flag attaches a terminal UI to a running server instance. | remote UIs | P-1010 |
| Security: UI clients (TUI, --remote-ui, --remote) reject API calls coming from the server by default; only UI events are accepted. | remote UIs | P-1437 |
| Embedded start-up handshake: a UI that launches the editor gets a pause before any user configuration is loaded. | remote UIs (--embed handshake) | P-0934 |
| An embedding UI can pass piped standard input through to the editor. | remote UIs (--embed stdin_fd) | P-0935 |
| An embedded instance can be started that waits for a UI to attach on stdio or on a listen address before loading the user's configuration. | remote UIs (--embed) | P-1020 |
| An embedded instance started with a listen address waits for a UI on that address. | remote UIs (--embed) | P-1558 |
| The editor can connect to an instance on another machine over SSH, installing itself and copying the local configuration there. | remote UIs (:connect over SSH) | P-1018 |
| Server hand-over on :connect: the editor detaches the UI and tells it which other server to attach to. | remote UIs (:connect) | P-0943 |
| The current UI can be switched to a different server instance, chosen by address or from a menu of discovered servers. | remote UIs (:connect) | P-1017 |
| The command to connect a UI to another server no longer has a bang form. | remote UIs (:connect) | P-1461 |
| A UI can connect to an editor on another machine over SSH, or pick a server from a menu. | remote UIs (:connect) | P-1487 |
| The current UI can be detached, leaving the editor running in the background for later reattachment. | remote UIs (:detach) | P-1016 |
| A UI can detach other UIs, or mark itself detachable so the editor survives an unexpected disconnect. | remote UIs (:detach) | P-1488 |
| Detach the UI and leave the editor running as a background server. | remote UIs (:detach) | P-1744 |
| Deprecated UI extensions: external wildmenu and the terminal-background UI option. | remote UIs (UI events) | P-0927 |
| Screen updates arrive as batched 'redraw' notifications that must be applied in order and only shown at a flush. | remote UIs (UI events) | P-0932 |
| The UI protocol is forward-compatible by rule: new event kinds and extra trailing parameters may appear and must be ignored. | remote UIs (UI events) | P-0933 |
| UI-relevant option values are pushed to the UI when it connects and whenever they change. | remote UIs (UI events) | P-0939 |
| The UI is told when the working directory changes. | remote UIs (UI events) | P-0940 |
| The UI is told whether the editor currently wants mouse input, per mode. | remote UIs (UI events) | P-0941 |
| The UI is told when to stop and resume drawing the cursor. | remote UIs (UI events) | P-0942 |
| Suspend, bell and menu-change notifications are delivered to the UI as events. | remote UIs (UI events) | P-0945 |
| Line-based grid protocol: the screen is one or more numbered cell grids, each updated a row segment at a time. | remote UIs (UI events) | P-0947 |
| Default colours are announced separately from highlight definitions. | remote UIs (UI events) | P-0948 |
| Highlights are sent as a table of numbered attribute sets that grid cells refer to by id. | remote UIs (UI events) | P-0949 |
| Highlight ids can be reused when the internal table fills up; the editor then redraws every affected cell. | remote UIs (UI events) | P-0950 |
| The UI learns which attribute set each built-in highlight group currently maps to, so its own widgets can match the colour scheme. | remote UIs (UI events) | P-0951 |
| A row update is a run of cells, each with text, an optional highlight id and an optional repeat count. | remote UIs (UI events) | P-0952 |
| Grids are cleared, destroyed and given the cursor by explicit events. | remote UIs (UI events) | P-0953 |
| Scrolling is sent as 'copy this rectangle of cells' rather than as new content. | remote UIs (UI events) | P-0954 |
| A legacy cell-based grid protocol is still emitted to UIs that do not ask for the line-based one. | remote UIs (UI events) | P-0955 |
| Semantic highlight state: a UI can ask to be told why each cell is highlighted, not just the final colours. | remote UIs (UI events) | P-0956 |
| Per-window grids: a UI can receive every window on its own grid and lay the windows out itself. | remote UIs (UI events) | P-0957 |
| Window placement events tell a multigrid UI where each window grid sits, and when it is hidden or closed. | remote UIs (UI events) | P-0958 |
| Floating-window placement is sent with both the logical anchor and a ready-made screen position, plus stacking information. | remote UIs (UI events) | P-0959 |
| External-window event: the UI is asked to show a window as a separate top-level window. | remote UIs (UI events) | P-0960 |
| The message area is its own grid in multigrid mode and may scroll up over the windows. | remote UIs (UI events) | P-0961 |
| Viewport events report which buffer lines each window shows, the cursor's buffer position, the line count and how far the view scrolled. | remote UIs (UI events) | P-0962 |
| The UI is told which margins of a window grid are not text (window bar, float borders). | remote UIs (UI events) | P-0963 |
| The UI receives the on-screen position of extmarks flagged as UI-watched whenever they are visible. | remote UIs (UI events) | P-0964 |
| The completion popup menu can be externalised: the UI draws it from item data, for both insert-mode completion and command-line wildmenu. | remote UIs (UI events) | P-0965 |
| The tab line can be externalised: the UI receives the list of tab pages and buffers and draws its own tab bar. | remote UIs (UI events) | P-0967 |
| The command line can be externalised: the UI receives its content, cursor, prompt and nesting level and draws it anywhere. | remote UIs (UI events) | P-0968 |
| The external command line is told to show a transient pending-key character. | remote UIs (UI events) | P-0969 |
| Multi-line command entry is sent as a context block above the external command line. | remote UIs (UI events) | P-0970 |
| Messages and dialogs can be externalised: instead of drawing them in the bottom lines the editor sends each message as a structured event. | remote UIs (UI events) | P-0971 |
| Each external message carries a kind, highlighted chunks, and flags saying whether it replaces, appends to or stands beside previous messages. | remote UIs (UI events) | P-0972 |
| The editor tells an external message UI when displayed messages should be cleared, and leaves the timing policy to the UI. | remote UIs (UI events) | P-0975 |
| Mode indicator, pending-command display and ruler are sent as separate message channels. | remote UIs (UI events; 'showmode', 'showcmd' and 'ruler' are 2.6) | P-0976 |
| Message history is sent to the UI on request as a list of past messages. | remote UIs (UI events; :messages and g&lt; are 2.6) | P-0977 |
| Server restart keeps the UI: on :restart the editor starts a new server and tells the UI where it is and which channel properties to restore. | remote UIs (UI events; :restart itself is 8.4) | P-0944 |
| External windows: a window can be handed to the UI to show as a separate top-level OS window. | remote UIs (external windows need a multigrid UI) | P-0116 |
| Cursor appearance is data-driven per mode: the UI receives a table of mode properties and an index into it on every mode change. | remote UIs (mode_info_set event; 'guicursor' itself is 8.2) | P-0938 |
| An extmark can be flagged for the UI to draw: the UI is told the mark's screen position whenever it is visible. | remote UIs (multigrid win_extmark events) | P-0138 |
| Multigrid UIs get composition information and absolute coordinates, and may let the editor choose the grid for a mouse event. | remote UIs (multigrid) | P-1691 |
| The UI tells the editor about its own state: resize requests, focus gained/lost, option changes. | remote UIs (nvim_ui_* calls, per api.md) | P-0936 |
| The user interface is a replaceable client: any process can attach over RPC, declare a screen size, and receive the screen as events. | remote UIs (nvim_ui_attach) | P-0928 |
| A UI that draws its own popup menu reports the menu's geometry back so the editor can page through items and align floats next to it. | remote UIs (nvim_ui_pum_* calls, per api.md) | P-0966 |
| An attached UI can publish an application-specific native window handle that scripts can read. | remote UIs (v:windowid is published by an attached UI) | P-0979 |
| UI message protocol: completion status messages are emitted with the progress kind. | remote UIs and UI events | P-1452 |
| UI message protocol no longer assumes a legacy message grid. | remote UIs and UI events | P-1591 |
| Empty messages have their own kind in the UI protocol. | remote UIs and UI events | P-1628 |
| The ruler is delivered as a message event when it is not part of the status line. | remote UIs and UI events | P-1630 |
| UI protocol: prompts are command-line events, hide events say whether the command line was aborted, and messages say whether they entered history. | remote UIs and UI events | P-1709 |
| Any client speaking the UI protocol can be the editor's front end, and several UIs can be attached to one editor instance at the same time. | remote UIs and msgpack-RPC | E-1400 |
| :detach detaches the current UI while the editor server keeps running in the background. | remote UIs and msgpack-RPC | E-1402 |
| :detach! marks the current UI as detachable so the server survives an unexpected disconnect. | remote UIs and msgpack-RPC | E-1403 |
| :connect attaches the current UI to a different editor server, or lists known servers to pick from. | remote UIs and msgpack-RPC | E-1405 |
| :connect ssh://[user@]host[:port] starts (or installs) the editor on a remote machine and attaches the UI to it over an SSH tunnel. | remote UIs and msgpack-RPC | E-1406 |
| The UI is decoupled from the editor core: every UI, including the built-in terminal UI, is a client of an editor server. | remote UIs and msgpack-RPC | P-0002 |
| The editor can be embedded as a child process and driven entirely through RPC, including by another instance of itself. | remote UIs and msgpack-RPC (--embed) | P-0035 |
| The editor can ask the UI to write raw bytes to the terminal it is running in. | remote UIs and the terminal UI (nvim_ui_send, per api.md) | P-0946 |
| Remote plugins: plugins written in any language run as co-processes connected over RPC, able to call the API, be called, and receive events. | remote plugins (rplugin) | P-1021 |
| A per-language plugin host is started lazily, only when one of its registered plugins is first needed. | remote plugins (rplugin) | P-1022 |
| A remote plugin exports commands, autocommands and functions with declared attributes. | remote plugins (rplugin) | P-1023 |
| Each exported handler is either synchronous (the editor blocks for the result) or asynchronous (fire and forget). | remote plugins (rplugin) | P-1024 |
| Remote plugins live in rplugin/{host}/ directories on the runtime path and are registered through a generated manifest. | remote plugins (rplugin) | P-1025 |
| The manifest location is fixed in the user data directory unless overridden by an environment variable. | remote plugins (rplugin) | P-1026 |
| Manifest declarations create stubs that bootstrap the host the first time a declared command, autocommand or function is used. | remote plugins (rplugin) | P-1027 |
| CTRL-_ toggles reverse insert direction ('revins') while typing, only when 'allowrevins' is set. | right-to-left | E-0253 |
| -A starts in Arabic mode and -H in Hebrew mode. | right-to-left | E-0948 |
| 'rightleft' displays a window right-to-left without changing how the file is stored. | right-to-left | E-1392 |
| 'revins' makes Insert mode type backwards: the cursor stays put and the inserted text moves right. | right-to-left | E-1393 |
| 'rightleftcmd' makes the command line right-to-left for certain modes such as search. | right-to-left | E-1394 |
| Known limits of right-to-left mode: CTRL-A/CTRL-X misbehave, 'textwidth' wrapping is disabled when both 'rightleft' and 'revins' are on, and mouse-pasted text arrives reversed. | right-to-left | E-1395 |
| 'arabic' is a compound switch for editing Arabic text: it turns on right-to-left display, shaping, the arabic keymap and 'delcombine'. | right-to-left | E-1495 |
| 'arabicshape' displays Arabic letters in their contextual forms. | right-to-left | E-1496 |
| swapmouse (opt-in): the meanings of the left and right mouse buttons are exchanged. | swapmouse | P-1424 |
| A script can interrupt a program that is being debugged by signalling its process. | termdebug | P-0841 |
| Bundled optional plugin termdebug: debug a program with gdb inside the editor, showing source, gdb console and program I/O in windows. | termdebug | P-1374 |
| termdebug lays out a gdb terminal window, a program terminal window and uses the current window for source, tracking the stop position. | termdebug | P-1375 |
| termdebug sets and clears breakpoints from the source window and shows them as numbered signs. | termdebug | P-1376 |
| termdebug drives execution with Ex commands: run with arguments, step, next, until, finish, continue, run-or-continue, stop. | termdebug | P-1377 |
| termdebug evaluates the expression under the cursor, a given expression or the Visual selection and shows the result in a floating window. | termdebug | P-1378 |
| termdebug navigates stack frames and offers extra windows for disassembly and local variables. | termdebug | P-1379 |
| termdebug raises user events before and after a debug session starts and stops. | termdebug | P-1380 |
| termdebug is configured through one dictionary: debugger command and argument filters, prompt mode, mappings, extra windows, popup menu, signs and window width. | termdebug | P-1381 |
| termdebug installs temporary mappings and popup-menu entries, restores them afterwards, and lets users send arbitrary gdb commands from their own mappings. | termdebug | P-1382 |
| termdebug can run gdb in a prompt buffer instead of a terminal (always on Windows), and talks to gdb through a hidden communication buffer. | termdebug | P-1383 |
| With numlock on, the TUI receives plain ASCII for keypad digits, so &lt;k0>-&lt;k9> and &lt;kPoint> mappings do not fire. | terminal UI | E-0006 |
| Running the editor without --embed/--headless starts a built-in terminal UI client that spawns the editor as an embedded server child and attaches to it. | terminal UI | E-1435 |
| The terminal type is guessed at startup from $TERM and its capabilities are read from the system terminfo database. | terminal UI | E-1436 |
| A built-in set of terminal definitions is used when no terminfo database or entry is available, mapping $TERM names (xterm, tmux, screen, linux, putty, rxvt, st, vte, iterm2, ghostty, win32con, vtpcon, ...) to built-in entries. | terminal UI | E-1437 |
| $NVIM_TERMDEFS (a JSON object) overrides individual fields of the built-in terminal definition. | terminal UI | E-1438 |
| Scrolling a window is redrawn using the terminal's scroll-region capability where possible. | terminal UI | E-1439 |
| Extended key encodings are negotiated at startup so that &lt;C-I>/&lt;Tab>, &lt;Esc>/&lt;C-[>, &lt;CR>/&lt;C-M> and &lt;NL>/&lt;C-J> can be told apart and mapped separately. | terminal UI | E-1440 |
| Terminal escape sequences are decoded to key codes using terminfo first, then generic CSI sequences that terminfo does not list. | terminal UI | E-1441 |
| The kitty keyboard protocol is partially supported, including keypad keys in the Unicode Private Use Area. | terminal UI | E-1442 |
| 256 colours are assumed by default for most terminal types regardless of terminfo. | terminal UI | E-1443 |
| With 'termguicolors' set, 24-bit colours are emitted in the terminal. | terminal UI | E-1444 |
| The editor can resize the host terminal on terminals that implement the dtterm resize extension. | terminal UI | E-1445 |
| The terminal cursor changes shape per mode (block to line in Insert mode, or whatever 'guicursor' specifies) on terminals that support it. | terminal UI | E-1446 |
| The size of the whole screen is determined from the terminal and follows terminal resizes. | terminal UI | E-1447 |
| Redraw cost can be reduced for slow terminals by turning off per-keystroke status updates and scrolling several lines at once. | terminal UI | E-1448 |
| Terminal-dependent settings can be made by testing $TERM (and related environment variables) in the config file. | terminal UI | E-1449 |
| 'termguicolors' switches highlighting to the gui colour attributes and is turned on automatically when the terminal is detected to support 24-bit colour. | terminal UI | E-1696 |
| 'termsync' buffers all output of one redraw cycle so the terminal shows each screen at once. | terminal UI | E-1697 |
| 'termbidi' hands bidirectional text handling and shaping over to the terminal. | terminal UI | E-1698 |
| 'ttyfast' enables start-up terminal queries (such as 'background' detection) that must wait for a reply or time out. | terminal UI | E-1700 |
| On a terminal without colours, highlighting falls back to bold, italic and underlined text. | terminal UI | E-1722 |
| The terminal UI client reports replies from the host terminal back to the server, where they become a variable and an event. | terminal UI | P-0859 |
| Terminal capability handling. | terminal UI | P-0924 |
| 24-bit colour is enabled automatically when the terminal supports it, and can be forced. | terminal UI | P-0925 |
| The terminal UI re-detects the background colour on resume and updates the background option. | terminal UI | P-1567 |
| The built-in terminal UI identifies itself on its channel and follows terminal theme changes. | terminal UI | P-1743 |
| Terminal UI: super and meta modifiers, terminal response event, bundled OSC 52 clipboard provider, synchronized redraw. | terminal UI | P-1778 |
| An environment variable disables the fast-terminal assumption at startup. | terminal UI ('ttyfast') | P-1541 |
| 'ttimeout' and 'ttimeoutlen' decide how long the terminal UI waits for a possibly incomplete key-code sequence. | terminal UI (0.6 accepts 'ttimeout' and 'ttimeoutlen') | E-1699 |
| A built-in OSC 52 clipboard provider copies (and where permitted pastes) through the host terminal, used automatically as a fallback. | terminal UI (OSC 52 clipboard) | P-0991 |
| OSC 52 is the fallback clipboard when no clipboard tool is found. | terminal UI (OSC 52 through a host terminal) | P-1715 |
| Progress is shown as a native terminal progress bar. | terminal UI (OSC 9;4 progress bar in the host terminal) | P-1688 |
| Terminal responses to device-attribute and APC queries are delivered to scripts. | terminal UI (TermResponse from the host terminal) | P-1687 |
| CTRL-Z, :suspend and :stop suspend the editor using OS job control. | terminal UI (job-control suspend; 8.2 adapts Ctrl-Z, :suspend, :stop to minimise) | E-0973 |
| A script can write raw bytes to the UI's output, e.g. terminal escape sequences. | terminal UI (nvim_ui_send) | P-1600 |
| Terminal palette colours are given by number or by one of 16 case-insensitive names that map differently on 8- and 16-colour terminals. | terminal UI (palette colours) | P-0172 |
| Raw terminal escape sequences can be attached to a group to produce non-standard terminal attributes. | terminal UI (raw escape sequences on a group) | P-0179 |
| Replies from the host terminal (the one the editor itself runs in) are delivered to scripts as an event. | terminal UI (replies from a host terminal) | P-0916 |
| A bundled script displays the terminal's colour capabilities for testing. | terminal UI (terminal colour test script) | P-0165 |
| The built-in terminal definitions can be overridden from the environment. | terminal UI (terminfo) | P-1568 |
| A script can send arbitrary bytes to the host terminal through the attached UI rather than writing to stdout itself. | terminal UI / remote UI | P-0860 |
| In a terminal that cannot show a character, a placeholder (such as a question mark) is displayed in its place and the text layout is preserved. | the terminal UI | E-1811 |
| In a terminal an ESC followed by a key within 'ttimeoutlen' milliseconds is read as ALT+key. | the terminal UI (ESC+key timing) | E-0593 |
| Terminal key codes following mapped characters may fail to be recognised, with workarounds. | the terminal UI (terminal key codes) | E-0589 |
| Editor messages are translated according to the locale using message catalogues in $VIMRUNTIME/lang/xx/LC_MESSAGES. | translated messages | E-1397 |
| When the chosen locale has no translated messages the editor silently falls back to English. | translated messages | E-1809 |
| A script can translate a message string through the message catalogue. | translated messages | P-0817 |
| The locale is taken from the environment ($LANG etc.) and can be changed for the session with :language. | translated messages (:language) | E-1391 |
| :language prints or sets the locale as a whole or per category: messages, ctype, time, collate. | translated messages (:language) | E-1396 |
| Menus are translated by :menutranslate {english} {mylang}, loaded from lang/menu_&lt;lang>.vim found via 'runtimepath'. | translated messages and menus | E-1398 |
| The menu language is fixed when the menus are loaded; changing it later means deleting all menus and loading them again, which discards user-defined menus. | translated messages and menus ('langmenu') | E-1810 |
