<* Credit goes to unibillium for reference *>
module terminfo @feat(POSIX);

import std::io;
import std::core::string;

excuse
{
	INVALID_TERM,
	INVALID_TERMINFO_DATA,
	CAP_ABSENT,
	CAP_CANCELLED
}

enum TerminfoType
{
	CONVENTIONAL,
	EXTENDED
}

struct Terminfo
{
	Allocator allocator;

	String term_names_buf;
	String[] term_names;
	TerminfoType type;

	// These point into "data", all are allocated arrays
	bool[] sec_bools;
	int[] sec_numbers;
	// If string is ABSENT_MARKER, then the capability is absent, otherwise if
	// it points to CANCELLED_MARKER, then it is cancelled.
	String[] sec_strings;
	char[] str_table;

	// Ncurses extended capabilties
	bool[] ext_bools;
	int[] ext_numbers;
	String[] ext_strings;
	// Extended capability names in order of: booleans, numbers and strings
	String[] ext_cnames;
	char[] ext_str_table;

	char num_size; // If numbers are 2 or 4 bytes (ncurses extension)
}

const char[1] ABSENT_MARKER @local    = { 1 };
const char[1] CANCELLED_MARKER @local = { 2 };

<*
 Load the terminfo for terminal "term". If "terminfo_dir" is not empty, then it
 is the terminfo directory tree to use. Otherwise "/usr/share/terminfo" is used.
*>
fn void? Terminfo.init(
	&self,
	Allocator allocator,
	String term,
	String terminfo_dir = { }
)
{
	if (term.len < 2) return INVALID_TERM~;

	// Terminfo file is located at "n/name", where "n" is the first character of
	// "name"
	String dir  = terminfo_dir;
	char prefix = term[0];

	if (dir == { }) dir = "/usr/share/terminfo";

	@pool()
	{
		DString path = path.tinit();

		path.append_string(dir);
		path.appendf("/%c/%s", prefix, term);

		File fp = file::open(path.str_view(), "r")!;
		defer fp.close();
		self.init_from_stream(allocator, &fp)!;
	};
}

<*
 Return the type of terminfo loaded.
*>
fn TerminfoType Terminfo.get_type(&self)
{
	return self.type;
}

fn void? read_bools(bool[] arr, InStream in) @inline
{
	for (short i = 0; i < arr.len; i++)
	{
		char byte = io::read_byte_using_read(in)!;

		if (byte != 0 && byte != 1 && byte != 0o376)
		{
			return INVALID_TERMINFO_DATA~;
		}
		arr[i] = (bool)byte;
	}
}

fn void? read_numbers(int[] arr, char num_size, InStream in) @inline
{
	for (short i = 0; i < arr.len; i++)
	{
		int nr;

		if (num_size == 2)
		{
			nr = io::read_le_short(in)!;
		}
		else
		{
			nr = io::read_le_int(in)!;
		}

		if (nr < -2) return INVALID_TERMINFO_DATA~;
		arr[i] = nr;
	}
}


fn void? read_bool_section(
	Allocator allocator,
	InStream in,
	short boollen,
	sz* offset,
	bool[]* bools
) @local
{
	*bools = alloc::new_array_try(allocator, bool, boollen)!;
	defer catch alloc::free(allocator, *bools);
	for (short i = 0; i < boollen; i++)
	{
		char byte = io::read_byte_using_read(in)!;

		if (byte != 0 && byte != 1 && byte != 0o376)
		{
			return INVALID_TERMINFO_DATA~;
		}
		bools.[i] = (bool)byte;
	}
	*offset += boollen;

	if (*offset % 2 != 0)
	{
		// Must pad to even byte
		io::read_byte_using_read(in)!;
		(*offset)++;
	}
}

fn void? read_number_section(
	Allocator allocator,
	InStream in,
	short numlen,
	char num_size,
	sz* offset,
	int[]* nrs
) @local
{
	*nrs = alloc::new_array_try(allocator, int, numlen)!;
	defer catch alloc::free(allocator, *nrs);
	for (short i = 0; i < numlen; i++)
	{
		int nr;

		if (num_size == 2)
		{
			nr = io::read_le_short(in)!;
		}
		else
		{
			nr = io::read_le_int(in)!;
		}

		if (nr < -2) return INVALID_TERMINFO_DATA~;
		nrs.[i] = nr;
	}
	*offset += numlen * (sz)num_size;
}

fn void? read_string_section(
	Allocator allocator,
	InStream in,
	short strslen,
	short nameslen, // 0 for the normal section
	short tablsz,
	sz* offset,
	char[]* table,
	String[]* strs,
	String[]* names // null for the normal section
) @local => @pool()
{
	short[] str_offs = alloc::new_array_try(tmem, short, strslen)!;
	for (short i = 0; i < strslen; i++)
	{
		str_offs[i] = io::read_le_short(in)!;
	}

	// Name offsets sit between the string offsets and the table
	short[] name_offs = alloc::new_array_try(tmem, short, nameslen)!;
	for (short i = 0; i < nameslen; i++)
	{
		name_offs[i] = io::read_le_short(in)!;
	}
	*offset += ((sz)strslen + nameslen) * 2;

	*table = alloc::new_array_try(allocator, char, tablsz)!;
	defer catch alloc::free(allocator, *table);
	io::read_all(in, *table)!;
	*offset += tablsz;

	if (tablsz > 0 && table.[table.len - 1] != '\0')
	{
		return INVALID_TERMINFO_DATA~;
	}

	*strs = alloc::new_array_try(allocator, String, strslen)!;
	defer catch alloc::free(allocator, *strs);

	sz names_start = 0; // NEW: one past the end of the last value

	for (short i = 0; i < strslen; i++)
	{
		short off = str_offs[i];

		if (off < -2) return INVALID_TERMINFO_DATA~;

		if (off == -1)
		{
			strs.[i] = (String)&ABSENT_MARKER;
		}
		else if (off == -2)
		{
			strs.[i] = (String)&CANCELLED_MARKER;
		}
		else if (off < tablsz)
		{
			strs.[i] = ((ZString)&(*table)[off]).str_view();

			sz end = off + strs.[i].len + 1; // +1 for the NUL
			if (end > names_start) names_start = end;
		}
		else
		{
			return INVALID_TERMINFO_DATA~;
		}
	}

	if (nameslen > 0)
	{
		*names = alloc::new_array_try(allocator, String, nameslen)!;
		defer catch alloc::free(allocator, *names);

		for (short i = 0; i < nameslen; i++)
		{
			sz off = names_start + name_offs[i];

			if (name_offs[i] < 0
				|| off >= tablsz) return INVALID_TERMINFO_DATA~;
			names.[i] = ((ZString)&(*table)[off]).str_view();
		}
	}
}

<*
 Read terminfo data from a stream

 @require (&in.size || &in.len) && &in.read
*>
fn void? Terminfo.init_from_stream(
	&self,
	Allocator allocator,
	InStream in
) @nodiscard
{
	*self = { };
	self.allocator = allocator;

	short magic, namelen, boollen, numlen, strslen, tablsz;

	magic = io::read_le_short(in)!;
	namelen = io::read_le_short(in)!;
	boollen = io::read_le_short(in)!;
	numlen = io::read_le_short(in)!;
	strslen = io::read_le_short(in)!;
	tablsz = io::read_le_short(in)!;

	if (magic == 0o432)
	{
		self.num_size = 2;
	}
	else if (magic == 0o1036)
	{
		// Ncurses extended number format
		self.num_size = 4;
	}

	if (namelen < 0 || boollen < 0 || numlen < 0 || strslen < 0 || tablsz < 0)
	{
		return INVALID_TERMINFO_DATA~;
	}

	sz offset = 12;

	// Read terminal names
	self.term_names_buf = (String)alloc::new_array_try(
		allocator,
		char,
		namelen
	)!;
	defer catch self.term_names_buf.free(allocator);
	io::read_all(in, self.term_names_buf)!;

	{
		// Must exclude NUL from length
		String buf         = self.term_names_buf[:self.term_names_buf.len - 1];
		Splitter tokenizer = buf.tokenize_all("|");
		sz n_names         = 0;

		// Get array size to allocate
		while (try tokenizer.next()) n_names++;
		tokenizer.reset();
		self.term_names = alloc::new_array_try(allocator, String, n_names)!;
		defer catch alloc::free(allocator, self.term_names);

		sz i = 0;
		while (try name = tokenizer.next()) self.term_names[i++] = name;
		offset += namelen;
	}

	// Get boolean capabilities
	read_bool_section(allocator, in, boollen, &offset, &self.sec_bools)!;

	// Read number capabilities
	read_number_section(
		allocator,
		in,
		numlen,
		self.num_size,
		&offset,
		&self.sec_numbers
	)!;

	// Read string capabilities + string table
	read_string_section(
		allocator,
		in,
		strslen,
		0,
		tablsz,
		&offset,
		&self.str_table,
		&self.sec_strings,
		null
	)!;

	sz total_size = -1;

	if (&in.len)
	{
		total_size = in.len();
	}
	else if (&in.size)
	{
		total_size = in.size()!;
	}

	if (tablsz % 2 != 0 && total_size - offset > 0)
	{
		// Pad to even byte
		(void)io::read_byte_using_read(in)!;
		offset++;
	}

	// Check for ncurses extended capabilities, if data size is larger than the
	// length indicated by the header.
	if (total_size == -1 || total_size - offset <= 10)
	{
		self.type = CONVENTIONAL;
		return;
	}

	short extboollen, extnumlen, extstrslen, extofflen, exttablsz;

	extboollen = io::read_le_short(in)!;
	extnumlen = io::read_le_short(in)!;
	extstrslen = io::read_le_short(in)!;
	extofflen = io::read_le_short(in)!;
	exttablsz = io::read_le_short(in)!;
	offset += 10;

	if (extboollen < 0 || extnumlen < 0 || extstrslen < 0 || extofflen < 0
		|| exttablsz < 0)
	{
		return INVALID_TERMINFO_DATA~;
	}

	short alllen = extboollen + extnumlen + extstrslen;

	// Read extended booleans
	read_bool_section(allocator, in, extboollen, &offset, &self.ext_bools)!;

	// Read extended numbers
	read_number_section(
		allocator,
		in,
		extnumlen,
		self.num_size,
		&offset,
		&self.ext_numbers
	)!;

	// Read extended string capabilities + string table
	read_string_section(
		allocator,
		in,
		extstrslen,
		alllen,
		exttablsz,
		&offset,
		&self.ext_str_table,
		&self.ext_strings,
		&self.ext_cnames
	)!;

	self.type = EXTENDED;
}

fn void Terminfo.release(&self)
{
	self.term_names_buf.free(self.allocator);
	alloc::free(self.allocator, self.term_names);
	alloc::free(self.allocator, self.sec_bools);
	alloc::free(self.allocator, self.sec_numbers);
	alloc::free(self.allocator, self.sec_strings);
	alloc::free(self.allocator, self.str_table);
	alloc::free(self.allocator, self.ext_bools);
	alloc::free(self.allocator, self.ext_numbers);
	alloc::free(self.allocator, self.ext_strings);
	alloc::free(self.allocator, self.ext_cnames);
	alloc::free(self.allocator, self.ext_str_table);
}

<*
 Return the boolean capability at "pos"
*>
fn bool? Terminfo.get_boolean(&self, short pos)
{
	// If position doesnt exist, then it is absent.
	if (pos >= self.sec_bools.len) return false;
	if ((char)self.sec_bools[pos] == 0o376) return CAP_CANCELLED~;

	return self.sec_bools[pos];
}

fn bool? Terminfo.boolean_cap(&self, TerminfoBooleanCap cap)
{
	return self.get_boolean((short)cap);
}

<*
 Return the number capability at "pos"
*>
fn int? Terminfo.get_number(&self, short pos)
{
	if (pos >= self.sec_numbers.len) return CAP_ABSENT~;

	int value = self.sec_numbers[pos];

	if (value == -2) return CAP_CANCELLED~;
	if (value == -1) return CAP_ABSENT~;

	return value;
}

fn int? Terminfo.number_cap(&self, TerminfoNumberCap cap)
{
	return self.get_number((short)cap);
}

<*
 Return the string capability at "pos"
*>
fn String? Terminfo.get_string(&self, short pos)
{
	if (pos >= self.sec_strings.len) return CAP_ABSENT~;

	String s = self.sec_strings[pos];

	if (s.ptr == &ABSENT_MARKER) return CAP_ABSENT~;
	if (s.ptr == &CANCELLED_MARKER) return CAP_CANCELLED~;

	return s;
}

fn String? Terminfo.string_cap(&self, TerminfoStringCap cap)
{
	return self.get_string((short)cap);
}

<*
 Get the capability enum from the terminfo name of the capability.

 @require $Enum == TerminfoBooleanCap || $Enum == TerminfoNumberCap || $Enum == TerminfoStringCap
*>
macro lookup(String cap, $Enum)
{
	return $Enum::lookup_field(name, cap)!;
}

<*
 Return the extended boolean capability named "ti_name"

 @require self.type == EXTENDED
*>
fn bool? Terminfo.ext_boolean_cap(&self, String ti_name)
{
	foreach (idx, name : self.ext_cnames)
	{
		if (idx >= self.ext_bools.len) break;
		if (name == ti_name)
		{
			return self.ext_bools[idx];
		}
	}
	return CAP_ABSENT~;
}

<*
 Return the extended number capability named "ti_name"

 @require self.type == EXTENDED
*>
fn int? Terminfo.ext_number_cap(&self, String ti_name)
{
	String[] names = self.ext_cnames[(self.ext_bools.len)..];

	foreach (idx, name : names)
	{
		if (idx >= self.ext_numbers.len) break;
		if (name == ti_name)
		{
			return self.ext_numbers[idx];
		}
	}
	return CAP_ABSENT~;
}

<*
 Return the extended string capability named "ti_name"

 @require self.type == EXTENDED
*>
fn String? Terminfo.ext_string_cap(&self, String ti_name)
{
	String[] names = self.ext_cnames[(self.ext_bools.len
		+ self.ext_numbers.len)..];

	foreach (idx, name : names)
	{
		if (idx >= self.ext_strings.len) break;
		if (name == ti_name)
		{
			return self.ext_strings[idx];
		}
	}
	return CAP_ABSENT~;
}
