module test_terminfo;

import terminfo;
import test_terminfo::linux;
import test_terminfo::xterm256color;
import test_terminfo::tmux;
import test_terminfo::screen256color;
import std::io;

const char[] XTERM256_DATA  = $embed("terminfo_files/x/xterm-256color");
const char[] LINUX_DATA     = $embed("terminfo_files/l/linux");
const char[] TMUX_DATA      = $embed("terminfo_files/t/tmux");
const char[] SCREEN256_DATA = $embed("terminfo_files/s/screen-256color");

<*
 Test each known capability against the expected value
*>
fn void test_terminfo() @test
{
	Terminfo ti;
	ByteReader xterm_buf;
	ByteReader linux_buf;
	ByteReader tmux_buf;
	ByteReader screen_buf;

	xterm_buf.init(XTERM256_DATA);
	linux_buf.init(LINUX_DATA);
	tmux_buf.init(TMUX_DATA);
	screen_buf.init(SCREEN256_DATA);

	String capname;

	@pool()
	{
		TerminfoBooleanCap? bool_cap;
		TerminfoNumberCap? nr_cap;
		TerminfoStringCap? str_cap;

		var $caps = {
			Xterm256colorBool,
			Xterm256colorNumber,
			Xterm256colorString,
			LinuxBool,
			LinuxNumber,
			LinuxString,
			TmuxBool,
			TmuxNumber,
			TmuxString,
			Screen256colorBool,
			Screen256colorNumber,
			Screen256colorString
		};
		var $caps_enum = {
			TerminfoBooleanCap,
			TerminfoNumberCap,
			TerminfoStringCap,
			TerminfoBooleanCap,
			TerminfoNumberCap,
			TerminfoStringCap,
			TerminfoBooleanCap,
			TerminfoNumberCap,
			TerminfoStringCap,
			TerminfoBooleanCap,
			TerminfoNumberCap,
			TerminfoStringCap
		};

		ti.init_from_stream(tmem, &xterm_buf)!!;

		$foreach $i, $c : $caps:
			$if $i == 3:
				ti.init_from_stream(tmem, &linux_buf)!!;
			$endif
			$if $i == 6:
				ti.init_from_stream(tmem, &tmux_buf)!!;
			$endif
			$if $i == 9:
				ti.init_from_stream(tmem, &screen_buf)!!;
			$endif
			// $foreach for every value is very slow to compile...
			foreach (b : $c.values)
			{
				capname = b.description;
				capname = capname.to_lower_tcopy();
				var $e = $caps_enum[$i];
				if (try terminfo::lookup(capname, $e))
				{
					$switch $e:
						$case TerminfoBooleanCap:
							bool_cap = terminfo::lookup(capname, $e);
							io::printfn("%s", capname);
							test::eq(ti.boolean_cap(bool_cap)!!, b.val);
						$case TerminfoNumberCap:
							nr_cap = terminfo::lookup(capname, $e);
							if (b.val == -1)
							{
								test::@error(
									ti.number_cap(nr_cap),
									terminfo::CAP_ABSENT
								);
							}
							else
							{
								test::eq(ti.number_cap(nr_cap)!!, b.val);
							}
						$case TerminfoStringCap:
							str_cap = terminfo::lookup(capname, $e);
							if (b.val == "")
							{
								test::@error(
									ti.string_cap(str_cap),
									terminfo::CAP_ABSENT
								);
							}
							else
							{
								test::eq(ti.string_cap(str_cap)!!, b.val);
							}
					$endswitch
				}
			}
		$endforeach
	};
}

<*
 Test extended capabilities
*>
fn void test_extended() @test
{
	Terminfo ti;
	ByteReader buf;

	buf.init(SCREEN256_DATA);

	ti.init_from_stream(mem, &buf)!!;
	defer ti.release();

	test::eq(ti.ext_boolean_cap("AX")!!, true);
	test::eq(ti.ext_boolean_cap("G0")!!, true);
	test::@error(ti.ext_boolean_cap("UNKNOWN"), terminfo::CAP_ABSENT);

	test::eq(ti.ext_number_cap("U8")!!, 1);
	test::@error(ti.ext_number_cap("HELLO"), terminfo::CAP_ABSENT);

	test::eq(ti.ext_string_cap("PE")!!, "\x1b[201~");
	test::eq(ti.ext_string_cap("S0")!!, "\x1b(%p1%c");
	test::@error(ti.ext_string_cap("HEY"), terminfo::CAP_ABSENT);
}

fn void out(void* udata, String str)
{
	DString* dstr = udata;
	dstr.append(str);
}

<*
 Test expansion of paramaterized capability strings
*>
fn void test_params() @test
{
	TerminfoState state;
	DString dstr;

	state.init(&out, &dstr, null, null);

	dstr.init(mem);
	defer dstr.free();

	terminfo::format(&state, "%p1%:-.01d%{100}", 1, "hi")!!;

	String str = dstr.str_view();
	test::eq(str, "1");
	dstr.clear();

	terminfo::format(
		&state,
		"%?%p1%{1}%=%tFirst%e%p1%{2}%=%tSecond%eOther%;",
		2,
	)!!;

	str = dstr.str_view();
	test::eq(str, "Second");
}
