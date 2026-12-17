module test_terminfo;

import terminfo;
import test_terminfo::linux;
import test_terminfo::xterm256color;
import test_terminfo::tmux;
import test_terminfo::screen256color;
import std::io;
import std::math;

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

macro void assert_expand(
	TerminfoState* state,
	String str,
	String expected,
	...,
	String expected_pad = { }
) @local => @pool()
{
	String res;

	if (expected_pad != { })
	{
		DString b;
		b.tinit();

		res = terminfo::expand_to_str(
			tmem,
			state,
			str,
			...$vaarg,
			pad: fn (udata, n, force, scale)
		{
			DString* b = udata;
			if (math::abs(n - n.floor()) < 0.001)
			{
				b.appendf("[%d%s%s]", n, scale ? "*" : "", force ? "/" : "");
			}
			else
			{
				b.appendf("[%.1f%s%s]", n, scale ? "*" : "", force ? "/" : "");
			}
		}, pad_udata: &b)!!;


		test::eq(b.str_view(), expected_pad);
	}
	else
	{
		res = terminfo::expand_to_str(tmem, state, str, ...$vaarg)!!;
	}
	test::eq(res, expected);
}

<*
 Test expansion of paramaterized capability strings
*>
fn void test_params_basic() @test => @pool()
{
	TerminfoState state;
	state.init();

	assert_expand(&state, "hello", "hello");
	assert_expand(&state, "100%%", "100%");
	assert_expand(&state, "%p1%d", "10", 10);
	assert_expand(&state, "%p2%d,%p1%d", "2,1", 1, 2);
	assert_expand(&state, "%p1%c", "A", 'A');
	assert_expand(&state, "%p1%s!", "hi!", "hi");
	assert_expand(&state, "%p1%l%d", "5", "hello");
}

fn void test_params_constants() @test => @pool()
{
	TerminfoState state;
	state.init();

	assert_expand(&state, "%{42}%d", "42");
	assert_expand(&state, "%'A'%c", "A");
	assert_expand(&state, "%'A'%d", "65");
}

fn void test_params_format() @test => @pool()
{
	TerminfoState state;
	state.init();

	assert_expand(&state, "%p1%3d", "  7", 7);
	assert_expand(&state, "%p1%02d", "07", 7);
	assert_expand(&state, "%p1%:-4d|", "7   |", 7);
	assert_expand(&state, "%p1%:+d", "+7", 7);
	assert_expand(&state, "%p1%x %p1%X %p1%o", "ff FF 377", 255);
	// Text after a flagged format must stay plain text
	assert_expand(&state, "%p1%02dm", "07m", 7);
}

fn void test_params_operators() @test => @pool()
{
	TerminfoState state;
	state.init();

	assert_expand(&state, "%p1%p2%+%d", "13", 10, 3);
	assert_expand(&state, "%p1%p2%-%d", "7", 10, 3);
	assert_expand(&state, "%p1%p2%*%d", "30", 10, 3);
	assert_expand(&state, "%p1%p2%/%d", "3", 10, 3);
	assert_expand(&state, "%p1%p2%m%d", "1", 10, 3);

	assert_expand(&state, "%p1%p2%&%d", "8", 12, 10);
	assert_expand(&state, "%p1%p2%|%d", "14", 12, 10);
	assert_expand(&state, "%p1%p2%^%d", "6", 12, 10);
	assert_expand(&state, "%p1%~%d", "-1", 0);

	assert_expand(&state, "%p1%p2%=%d", "0", 10, 3);
	assert_expand(&state, "%p1%p2%>%d", "1", 10, 3);
	assert_expand(&state, "%p1%p2%<%d", "0", 10, 3);

	assert_expand(&state, "%p1%p2%A%d", "0", 1, 0);
	assert_expand(&state, "%p1%p2%O%d", "1", 1, 0);
	assert_expand(&state, "%p1%!%d", "1", 0);
	assert_expand(&state, "%p1%!%d", "0", 5);
}

fn void test_params_variables() @test => @pool()
{
	TerminfoState state;
	state.init();

	assert_expand(&state, "%p1%Pa%ga%d%ga%d", "55", 5);

	// Static variables persist between calls
	assert_expand(&state, "%p1%PA", "", 9);
	assert_expand(&state, "%gA%d", "9");
}

fn void test_params_conditionals() @test => @pool()
{
	TerminfoState state;
	state.init();

	// No else
	assert_expand(&state, "a%?%p1%tb%;c", "abc", 1);
	assert_expand(&state, "a%?%p1%tb%;c", "ac", 0);

	// Nested
	String nested = "%?%p1%t%?%p2%tA%eB%;%eC%;";
	assert_expand(&state, nested, "A", 1, 1);
	assert_expand(&state, nested, "B", 1, 0);
	assert_expand(&state, nested, "C", 0, 1);

	// Else-if chain
	String chain = "%?%p1%{1}%=%tone%e%p1%{2}%=%ttwo%emany%;";
	assert_expand(&state, chain, "one", 1);
	assert_expand(&state, chain, "two", 2);
	assert_expand(&state, chain, "many", 3);
}

fn void test_params_real_capabilities() @test => @pool()
{
	TerminfoState state;
	state.init();

	// Cursor position (cup)
	assert_expand(&state, "\e[%i%p1%d;%p2%dH", "\e[6;11H", 5, 10);

	// 256 color foreground (setaf)
	String setaf = "\e[%?%p1%{8}%<%t3%p1%d%e%p1%{16}%<%t9%p1%{8}%-%d%e38;5;%p1%d%;m";
	assert_expand(&state, setaf, "\e[31m", 1);
	assert_expand(&state, setaf, "\e[90m", 8);
	assert_expand(&state, setaf, "\e[38;5;196m", 196);
}

fn void test_params_padding() @test
{
	TerminfoState state;
	state.init();

	assert_expand(&state, "a$<5>b", "ab", expected_pad: "[5]");
	assert_expand(&state, "$<50>", "", expected_pad: "[50]");
	assert_expand(&state, "$<3*>", "", expected_pad: "[3*]");
	assert_expand(&state, "$<3/>", "", expected_pad: "[3/]");
	assert_expand(&state, "$<3*/>", "", expected_pad: "[3*/]");
	assert_expand(&state, "$<3.5*/>", "", expected_pad: "[3.5*/]");
	assert_expand(&state, "cost $5", "cost $5");
}

fn void assert_error(fault expected, String str, params...) @local => @pool()
{
	TerminfoState state;
	state.init();
	test::@error(
		terminfo::expand_to_str(tmem, &state, str, ...params),
		expected
	);
}

fn void test_error_types() @test
{
	assert_error(terminfo::EXPECTED_INTEGER, "%p1%d", "hi");
	assert_error(terminfo::EXPECTED_INTEGER, "%p1%c", "hi");
	assert_error(terminfo::EXPECTED_INTEGER, "%p1%{1}%+%d", "hi");
	assert_error(terminfo::EXPECTED_INTEGER, "%?%p1%tx%;", "hi");
	assert_error(terminfo::EXPECTED_INTEGER, "%i", "a", "b");

	assert_error(terminfo::EXPECTED_STRING, "%p1%s", 5);
	assert_error(terminfo::EXPECTED_STRING, "%p1%l%d", 5);
}

fn void test_error_stack() @test => @pool()
{
	// Popping an empty stack
	assert_error(terminfo::EXPECTED_PARAM, "%d");
	assert_error(terminfo::EXPECTED_PARAM, "%{1}%+%d");

	// %i needs two parameters
	assert_error(terminfo::EXPECTED_PARAM, "%i", 1);

	// STACK_SIZE is 128, so push 129 values
	DString b;
	b.tinit();
	for (int i = 0; i < 129; i++) b.append_string("%{1}");

	assert_error(terminfo::STACK_FULL, b.copy_str(tmem));
}

fn void test_error_syntax() @test
{
	assert_error(terminfo::UNEXPECTED_CHARACTER, "%");
	assert_error(terminfo::UNEXPECTED_CHARACTER, "%3");
	assert_error(terminfo::UNEXPECTED_CHARACTER, "%'a");
	assert_error(terminfo::UNEXPECTED_CHARACTER, "%'ab'");
}

fn void test_error_conditionals() @test
{
	assert_error(terminfo::NOT_IN_IF_STATEMENT, "%;");
	assert_error(terminfo::NOT_IN_IF_STATEMENT, "%e");
	assert_error(terminfo::NOT_IN_IF_STATEMENT, "%p1%t", 1);

	// missing %; on each path
	assert_error(terminfo::IF_STATEMENT_INCOMPLETE, "%?%p1%tx", 1);
	assert_error(terminfo::IF_STATEMENT_INCOMPLETE, "%?%p1%tx", 0);
	assert_error(terminfo::IF_STATEMENT_INCOMPLETE, "%?%p1%ta%eb", 1);
}
