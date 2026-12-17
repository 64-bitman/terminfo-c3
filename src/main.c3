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
