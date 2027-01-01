{ The functions of the query language: one line for each, with the SQL of every database.

    Add('abs', 'n', '1', 'abs(%1)', '', '');

  This unit is only the table: it knows nothing of trees and classes. Whoever translates a query
  (pasbernate.core) looks for the function here, checks what it is given and fills the SQL.

  Takes: one letter for each thing the function is given, and a "+" at the end when the last one can
  be there any number of times more.
    t  a text                       x  a text of one character, written there or a parameter
    i  a whole number               f  a number with decimals        n  either of the two
    p  a whole number that is a position or a length (PostgreSQL wants it short: an integer)
    c  anything, of the same kind as the others with the letter c
    D  a date                       d  a date, a date with time, an instant
    h  a time                       m  a date with time, an instant
    w  a date, a time, a date with time
  Gives: t, i, f, D, h, m as above; 1: the kind of the first thing given; c: the kind the c have together.

  The SQL: what comes second and third is '' when it is the same as the first. %1 … %9 are what the
  function is given (each can be written more than once), %* all of it after commas, %| all of it joined
  by ||, %N true when something of it is NULL. A fixed text never has quotes, which a host may refuse: %Z
  («00»), %M (« 00:00:00»), %G («%.15g») are bound like any other value.

  With the same name and the same number of things, the first line whose letters fit is the one. }
unit pasbernate.functions;

interface

uses
  SysUtils, StrUtils, Generics.Collections;

type
  TOrmFunction = class
  public
    Name, Takes, Gives: string;
    Sqlite, Postgres, Mysql: string;
    { How many things it is given; with Variadic, at least that many. }
    Count: Int;
    Variadic: Boolean;
    { True if one text serves every database: only these have a place in a fixed filter, which is
      translated once for all. }
    Portable: Boolean;
    function Accepts(Given: Int): Boolean;
    { The letter of the thing at that place, from 0. }
    function LetterOf(Index: Int): string;
  end;

{ All of them, in the order they are tried. Filled when the program starts, never written after. }
function OrmFunctions: TList<TOrmFunction>;
{ How a function is written: substring(text, start [, length]). }
function OrmFunctionUsage(const Name: string): string;
{ The names, for a message. }
function OrmFunctionNames: string;

implementation

var
  GFunctions: TList<TOrmFunction>;
  GUsages: TOrderedDictionary<string, string>;

function TOrmFunction.Accepts(Given: Int): Boolean;
begin
  Result := (Given = Count) or (Variadic and (Given > Count));
end;

function TOrmFunction.LetterOf(Index: Int): string;
begin
  if Index >= Count then
    Result := Copy(Takes, Count - 1, 1)
  else
    Result := Copy(Takes, Index, 1);
end;

function OrmFunctions: TList<TOrmFunction>;
begin
  Result := GFunctions;
end;

function OrmFunctionUsage(const Name: string): string;
begin
  if not GUsages.TryGetValue(Name, Result) then
    Result := Name;
end;

function OrmFunctionNames: string;
var
  Index: Int;
begin
  Result := '';
  for Index := 0 to GUsages.Count - 1 do
  begin
    if Index > 0 then
      Result := Result + ', ';
    Result := Result + GUsages.Keys[Index];
  end;
end;

procedure Add(const Name, Takes, Gives, Sqlite, Postgres, Mysql: string);
var
  Line: TOrmFunction;
begin
  Line := TOrmFunction.Create();
  Line.Name := Name;
  Line.Takes := Takes;
  Line.Gives := Gives;
  Line.Variadic := Copy(Takes, Length(Takes) - 1, 1) = '+';
  Line.Count := Length(Takes);
  if Line.Variadic then
    Line.Count := Line.Count - 1;
  Line.Sqlite := Sqlite;
  Line.Postgres := Postgres;
  Line.Mysql := Mysql;
  if Postgres = '' then
    Line.Postgres := Sqlite;
  if Mysql = '' then
    Line.Mysql := Sqlite;
  Line.Portable := (Line.Postgres = Sqlite) and (Line.Mysql = Sqlite) and (Pos('p', Takes) < 0) and (Pos('x', Takes) < 0);
  GFunctions.Add(Line);
end;

{ A part of a date, which SQLite keeps as a text: year(x), and extract(year from x). }
procedure AddPart(const Name, Letter: string; Start, Long: Int);
begin
  Add(Name, Letter, 'i', 'cast(substr(%1, ' + IntToStr(Start) + ', ' + IntToStr(Long) + ') as integer)',
    'cast(floor(extract(' + Name + ' from %1)) as integer)', 'extract(' + Name + ' from %1)');
end;

initialization
  GFunctions := TList<TOrmFunction>.Create();
  GUsages := TOrderedDictionary<string, string>.Create();

  { ---- texts ---- }
  Add('lower', 't', 't', 'lower(%1)', '', '');
  Add('upper', 't', 't', 'upper(%1)', '', '');
  { the number of characters, not of bytes }
  Add('length', 't', 'i', 'length(%1)', 'char_length(%1)', 'char_length(%1)');
  Add('concat', 'tt+', 't', '(%|)', '', 'concat(%*)');
  Add('substring', 'tp', 't', 'substr(%1, %2)', '', '');
  Add('substring', 'tpp', 't', 'substr(%1, %2, %3)', '', '');
  Add('left', 'tp', 't', 'substr(%1, 1, %2)', 'left(%1, %2)', 'left(%1, %2)');
  Add('right', 'tp', 't', 'substr(%1, max(length(%1) - %2, 0) + 1)', 'right(%1, %2)', 'right(%1, %2)');
  Add('locate', 'tt', 'i', 'instr(%2, %1)', 'strpos(%2, %1)', 'locate(%1, %2)');
  Add('locate', 'ttp', 'i', 'case when instr(substr(%2, %3), %1) = 0 then 0 else instr(substr(%2, %3), %1) + %3 - 1 end',
    'case when strpos(substr(%2, %3), %1) = 0 then 0 else strpos(substr(%2, %3), %1) + %3 - 1 end', 'locate(%1, %2, %3)');
  Add('position', 'tt', 'i', 'instr(%2, %1)', 'strpos(%2, %1)', 'locate(%1, %2)');
  Add('replace', 'ttt', 't', 'replace(%1, %2, %3)', '', '');
  Add('trim', 't', 't', 'trim(%1)', '', '');
  Add('trim leading', 't', 't', 'ltrim(%1)', '', '');
  Add('trim trailing', 't', 't', 'rtrim(%1)', '', '');
  Add('trim both', 't', 't', 'trim(%1)', '', '');
  Add('trim leading', 'xt', 't', 'ltrim(%2, %1)', '', 'trim(leading %1 from %2)');
  Add('trim trailing', 'xt', 't', 'rtrim(%2, %1)', '', 'trim(trailing %1 from %2)');
  Add('trim both', 'xt', 't', 'trim(%2, %1)', 'btrim(%2, %1)', 'trim(both %1 from %2)');
  { SQLite has no repeat: as many zero bytes as asked for, each written «00» and replaced }
  Add('repeat', 'tp', 't', 'case when %2 is null then null else replace(hex(zeroblob(%2)), %Z, %1) end', 'repeat(%1, %2)', 'repeat(%1, %2)');
  Add('pad leading', 'tpx', 't',
    'case when length(%1) >= %2 then substr(%1, 1, %2) else replace(hex(zeroblob(%2 - length(%1))), %Z, %3) || %1 end',
    'lpad(%1, %2, %3)', 'lpad(%1, %2, %3)');
  Add('pad trailing', 'tpx', 't',
    'case when length(%1) >= %2 then substr(%1, 1, %2) else %1 || replace(hex(zeroblob(%2 - length(%1))), %Z, %3) end',
    'rpad(%1, %2, %3)', 'rpad(%1, %2, %3)');

  { ---- what can be NULL ---- }
  Add('coalesce', 'cc+', 'c', 'coalesce(%*)', '', '');
  Add('ifnull', 'cc', 'c', 'coalesce(%*)', '', '');
  Add('nullif', 'cc', 'c', 'nullif(%*)', '', '');
  { NULL if something is NULL, everywhere: PostgreSQL by itself would skip it }
  Add('least', 'cc+', 'c', 'min(%*)', 'case when %N then null else least(%*) end', 'least(%*)');
  Add('greatest', 'cc+', 'c', 'max(%*)', 'case when %N then null else greatest(%*) end', 'greatest(%*)');

  { ---- numbers ---- }
  Add('abs', 'n', '1', 'abs(%1)', '', '');
  Add('mod', 'ii', 'i', '(%1 % %2)', '', '');
  Add('sign', 'n', 'i', 'sign(%1)', 'cast(sign(%1) as integer)', 'sign(%1)');
  Add('sqrt', 'n', 'f', 'sqrt(%1)', 'sqrt(cast(%1 as double precision))', 'sqrt(%1)');
  Add('power', 'nn', 'f', 'power(%1, %2)', 'power(cast(%1 as double precision), cast(%2 as double precision))', 'power(%1, %2)');
  Add('floor', 'i', 'i', '%1', '', '');
  Add('floor', 'n', 'f', 'floor(%1)', '', '');
  Add('ceiling', 'i', 'i', '%1', '', '');
  Add('ceiling', 'n', 'f', 'ceiling(%1)', '', '');
  { a half goes away from zero: PostgreSQL, MySQL and MariaDB do it for exact numbers only }
  Add('round', 'i', 'i', '%1', '', '');
  Add('round', 'n', 'f', 'round(%1)', 'cast(round(cast(%1 as numeric)) as double precision)', '(round(cast(%1 as decimal(65,30))) + 0e0)');
  Add('round', 'np', 'f', 'round(%1, %2)', 'cast(round(cast(%1 as numeric), %2) as double precision)',
    '(round(cast(%1 as decimal(65,30)), %2) + 0e0)');

  { ---- dates ---- }
  AddPart('year', 'd', 1, 4);
  AddPart('month', 'd', 6, 2);
  AddPart('day', 'd', 9, 2);
  AddPart('hour', 'h', 1, 2);
  AddPart('hour', 'm', 12, 2);
  AddPart('minute', 'h', 4, 2);
  AddPart('minute', 'm', 15, 2);
  AddPart('second', 'h', 7, 2);
  AddPart('second', 'm', 18, 2);

  { ---- from a type to another: cast(x as String), str(x), extract(date from x) ---- }
  Add('cast text', 't', 't', '%1', '', '');
  { on MySQL and MariaDB concat() rather than cast(): the text it gives takes the collation of what it meets }
  Add('cast text', 'i', 't', 'cast(%1 as text)', '', 'concat(%1)');
  { SQLite would write 5.0 }
  Add('cast text', 'f', 't', 'case when %1 is null then null else printf(%G, %1) end', 'cast(%1 as text)', 'concat(%1)');
  Add('cast text', 'w', 't', '%1', 'cast(%1 as text)', 'concat(%1)');
  Add('cast integer', 'i', 'i', '%1', '', '');
  { the decimals are cut: PostgreSQL, MySQL and MariaDB by themselves would round }
  Add('cast integer', 'n', 'i', 'cast(%1 as integer)', 'cast(trunc(%1) as bigint)', 'cast(truncate(%1, 0) as signed)');
  Add('cast integer', 't', 'i', 'cast(%1 as integer)', 'cast(%1 as bigint)', 'cast(%1 as signed)');
  Add('cast float', 'n', 'f', 'cast(%1 as real)', 'cast(%1 as double precision)', '(%1 + 0e0)');
  Add('cast float', 't', 'f', 'cast(%1 as real)', 'cast(%1 as double precision)', '(%1 + 0e0)');
  Add('cast date', 'd', 'D', 'substr(%1, 1, 10)', 'cast(%1 as date)', 'cast(%1 as date)');
  Add('cast date', 't', 'D', 'substr(%1, 1, 10)', 'cast(%1 as date)', 'cast(concat(%1) as date)');
  Add('cast time', 'h', 'h', '%1', '', '');
  Add('cast time', 'm', 'h', 'substr(%1, 12, 8)', 'cast(%1 as time)', 'cast(%1 as time)');
  Add('cast time', 't', 'h', '%1', 'cast(%1 as time)', 'cast(concat(%1) as time)');
  Add('cast datetime', 'm', 'm', '%1', '', '');
  Add('cast datetime', 'D', 'm', '(%1 || %M)', 'cast(%1 as timestamp)', 'cast(%1 as datetime)');
  Add('cast datetime', 't', 'm', '%1', 'cast(%1 as timestamp)', 'cast(concat(%1) as datetime)');

  { ---- how they are written: also the list a message gives ---- }
  GUsages.Add('lower', 'lower(text)');
  GUsages.Add('upper', 'upper(text)');
  GUsages.Add('trim', 'trim([[leading | trailing | both] [character] from] text)');
  GUsages.Add('length', 'length(text)');
  GUsages.Add('concat', 'concat(text, text, …)');
  GUsages.Add('substring', 'substring(text, start [, length])');
  GUsages.Add('left', 'left(text, length)');
  GUsages.Add('right', 'right(text, length)');
  GUsages.Add('locate', 'locate(pattern, text [, start])');
  GUsages.Add('position', 'position(pattern in text)');
  GUsages.Add('replace', 'replace(text, pattern, replacement)');
  GUsages.Add('pad', 'pad(text with length leading | trailing [character])');
  GUsages.Add('repeat', 'repeat(text, times)');
  GUsages.Add('coalesce', 'coalesce(x, y, …)');
  GUsages.Add('ifnull', 'ifnull(x, y)');
  GUsages.Add('nullif', 'nullif(x, y)');
  GUsages.Add('least', 'least(x, y, …)');
  GUsages.Add('greatest', 'greatest(x, y, …)');
  GUsages.Add('abs', 'abs(number)');
  GUsages.Add('mod', 'mod(number, divisor)');
  GUsages.Add('sign', 'sign(number)');
  GUsages.Add('sqrt', 'sqrt(number)');
  GUsages.Add('power', 'power(number, exponent)');
  GUsages.Add('floor', 'floor(number)');
  GUsages.Add('ceiling', 'ceiling(number)');
  GUsages.Add('round', 'round(number [, places])');
  GUsages.Add('cast', 'cast(x as Type)');
  GUsages.Add('str', 'str(x)');
  GUsages.Add('extract', 'extract(field from x)');
  GUsages.Add('year', 'year(date)');
  GUsages.Add('month', 'month(date)');
  GUsages.Add('day', 'day(date)');
  GUsages.Add('hour', 'hour(time)');
  GUsages.Add('minute', 'minute(time)');
  GUsages.Add('second', 'second(time)');
  GUsages.Add('size', 'size(list)');

end.