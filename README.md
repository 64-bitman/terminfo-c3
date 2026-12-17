# Terminfo parsing library for C3

This library only handles reading terminfo files, with utility functions for
expanding parameterized string capabilities. It supports the ncurses extended
number format and the extended storage format.

This library has only been tested on C3 0.8.6 and 0.8.7, however it will likely
work for slightly older versions as well.

# Getting started

Add the library to the `lib/` directory in your project. For example, as a git
submodule:
```
git submodule add https://github.com/64-bitman/terminfo-c3.git lib/terminfo.c3l
```

Then update your `project.json`:
```json
"dependency-search-paths": [ "lib" ],
"dependencies": [ "terminfo" ]
```

# Running tests

Use the existing `c3c` testing infrastructure:
```
c3c test
```

# Example

```c3
module myapp;

import terminfo;
import std::io;

fn int main(String[] args) => @pool()
{
	if (args.len < 2) return 1;

	Terminfo ti;

	// Practical usage will catch faults and handle accordingly.
	ti.init(tmem, args[1])!!;

	// boolean_cap(), number_cap(), and string_cap() will fault if the
	// capability is absent or cancelled (see `man 5 term` for more
	// information).

	bool has_alt = ti.boolean_cap(HAS_META_KEY)!!;

	io::printfn("Supports alt key: %s", has_alt);

	int cols = ti.number_cap(COLUMNS)!!;

	io::printfn("Number of columns: %d", cols);

	String bel_seq = ti.string_cap(BELL)!!;

	io::printfn("Escape sequence to trigger bell: %s", bel_seq.escape(tmem));

	// Get extended capabilities if possible. see `man 5 user_caps` for more
	// information.
	if (ti.get_type() == EXTENDED)
	{
		String mouse_seq = ti.ext_string_cap("xm")!!;

		io::printfn(
			"Escape sequence returned by mouse responses: %s",
			mouse_seq.escape(tmem)
		);

		// Terminfo strings can have parameters (all the way to conditionals!),
		// see the section "Parameterized Strings" in `man 5 terminfo` to learn
		// more. This library provides a way to expand these parameters, as
		// shown here:

		TerminfoState state; // This holds static variables
		String expand = terminfo::expand_to_str(
			tmem,
			&state,
			mouse_seq,
			0,
			0,
			1,
			0,
			0,
			10,
			10
		)!!;

		io::printfn("Expanded parameters: %s", expand.escape(tmem));
	}
	return 0;
}
```

Example output:
```
$ build/example "xterm-256color"
Supports alt key: true
Number of columns: 80
Escape sequence to trigger bell: "\x07"
Escape sequence returned by mouse responses: "\x1b[<%i%p3%d;%p1%d;%p2%d;%?%p4%tM%em%;"
Expanded parameters: "\x1b[<1;1;1;m"
```
