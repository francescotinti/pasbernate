(* Writes the descriptors (TOrmClass) of the classes of a program, which Hibernate would learn by
   reflection: Blaise has none.

   It reads the text of one or more units and, in their interface part, finds the classes that have
   a method named Mapping (the @Entity of this library): procedure Mapping(Into: TOrmMapping). For
   each one it writes a descriptor class, and a unit that adds them all to OrmClasses() in its
   initialization: using that unit is enough.

   What becomes a property: the fields and the properties of the public and published sections,
   the inherited ones included (when the ancestor is in the units given), of these types: string,
   the integers, Boolean, Float64 or Double, TDate, TTime, TDateTime, TInstant. A member that is
   another described class is a linked object; a TList of a described class is a linked list. A
   member of any other type is not described: it cannot be a column. A property with no write is
   described as read-only (the plan takes it as computed, with no column).

   The class needs a constructor with no parameters. *)
unit pasbernate.generator;

interface

uses
  SysUtils, StrUtils, Generics.Collections;

type
  TOrmSource = class
  public
    { the file name, for the messages }
    FileName: string;
    Text: string;
  end;

{ Writes into Output the unit UnitName. With All, every class of the units is described, not only
  those with a Mapping method (their mapping then comes from OrmDeclareMapping). False, with the
  reason in Problem, if there is nothing to describe or two classes have the same name. }
function OrmGenerateDescriptors(Sources: TList<TOrmSource>; const UnitName: string; All: Boolean;
  out Output, Problem: string): Boolean;

implementation

const
  LineEnd = #10;

type
  TMember = class
  public
    Name, TypeName: string;
    Readable, Writable, Hidden: Boolean;
  end;

  TParsedClass = class
  public
    Name, Parent, UnitName: string;
    HasMapping: Boolean;
    Members: TList<TMember>;
  end;

  TReader = class
  public
    Words: TList<String>;
    Limit: Int;
    function Lower(Index: Int): string;
    function Word(Index: Int): string;
    function AfterSemicolon(Index: Int): Int;
    function AfterDirectives(Index: Int): Int;
    function ReadBody(Found: TParsedClass; Index: Int): Int;
  end;

function IsWordCode(Code: Int): Boolean;
begin
  Result := ((Code >= 65) and (Code <= 90)) or ((Code >= 97) and (Code <= 122)) or ((Code >= 48) and (Code <= 57))
    or (Code = 95);
end;

(* The words and the symbols of a source, without comments; a text literal is one apostrophe. *)
function WordsOf(const Text: string): TList<String>;
var
  Index, Start, Code, Size: Int;
begin
  Result := TList<String>.Create();
  Size := Length(Text);
  Index := 0;
  while Index < Size do
  begin
    Code := Ord(Text[Index]);
    if Code <= 32 then
      Index := Index + 1
    else if Code = 123 then
    begin
      while (Index < Size) and (Ord(Text[Index]) <> 125) do
        Index := Index + 1;
      Index := Index + 1;
    end
    else if (Code = 40) and (Index + 1 < Size) and (Ord(Text[Index + 1]) = 42) then
    begin
      Index := Index + 2;
      while (Index + 1 < Size) and not ((Ord(Text[Index]) = 42) and (Ord(Text[Index + 1]) = 41)) do
        Index := Index + 1;
      Index := Index + 2;
    end
    else if (Code = 47) and (Index + 1 < Size) and (Ord(Text[Index + 1]) = 47) then
    begin
      while (Index < Size) and (Ord(Text[Index]) <> 10) do
        Index := Index + 1;
    end
    else if Code = 39 then
    begin
      Index := Index + 1;
      while (Index < Size) and (Ord(Text[Index]) <> 39) do
        Index := Index + 1;
      Index := Index + 1;
      Result.Add(Chr(39));
    end
    else if IsWordCode(Code) then
    begin
      Start := Index;
      while (Index < Size) and (IsWordCode(Ord(Text[Index]))
        or ((Ord(Text[Index]) = 46) and (Index + 1 < Size) and IsWordCode(Ord(Text[Index + 1])) and (Index > Start))) do
        Index := Index + 1;
      Result.Add(Copy(Text, Start, Index - Start));
    end
    else
    begin
      Result.Add(Copy(Text, Index, 1));
      Index := Index + 1;
    end;
  end;
end;

function TReader.Word(Index: Int): string;
begin
  if (Index >= 0) and (Index < Limit) then
    Result := Words[Index]
  else
    Result := '';
end;

function TReader.Lower(Index: Int): string;
begin
  Result := LowerCase(Word(Index));
end;

(* The index after the semicolon that ends the declaration starting at Index. *)
function TReader.AfterSemicolon(Index: Int): Int;
var
  Depth: Int;
begin
  Depth := 0;
  while Index < Limit do
  begin
    if (Words[Index] = '(') or (Words[Index] = '[') then
      Depth := Depth + 1
    else if (Words[Index] = ')') or (Words[Index] = ']') then
      Depth := Depth - 1
    else if (Words[Index] = ';') and (Depth <= 0) then
      Exit(Index + 1);
    Index := Index + 1;
  end;
  Result := Limit;
end;

function IsDirective(const Lowered: string): Boolean;
begin
  Result := (Lowered = 'virtual') or (Lowered = 'override') or (Lowered = 'abstract') or (Lowered = 'overload')
    or (Lowered = 'static') or (Lowered = 'inline') or (Lowered = 'reintroduce') or (Lowered = 'final')
    or (Lowered = 'dynamic') or (Lowered = 'default');
end;

function TReader.AfterDirectives(Index: Int): Int;
begin
  while IsDirective(Lower(Index)) and (Word(Index + 1) = ';') do
    Index := Index + 2;
  Result := Index;
end;

function IsStop(const Lowered: string): Boolean;
begin
  Result := (Lowered = 'read') or (Lowered = 'write') or (Lowered = 'index') or (Lowered = 'default')
    or (Lowered = 'stored') or (Lowered = ';') or (Lowered = '');
end;

(* The members of a class, from after its heading to after its end. *)
function TReader.ReadBody(Found: TParsedClass; Index: Int): Int;
var
  Visible, Hidden: Boolean;
  Lowered, TypeText: string;
  Names: TList<String>;
  Added: TMember;
  Position, Each: Int;
begin
  Visible := True;
  Hidden := True;
  while Index < Limit do
  begin
    Lowered := Lower(Index);
    if Lowered = 'end' then
      Exit(Index + 1);
    if (Lowered = 'private') or (Lowered = 'protected') then
    begin
      Visible := False;
      Index := Index + 1;
    end
    else if Lowered = 'public' then
    begin
      Visible := True;
      Hidden := True;
      Index := Index + 1;
    end
    else if Lowered = 'published' then
    begin
      Visible := True;
      Hidden := False;
      Index := Index + 1;
    end
    else if (Lowered = 'strict') or (Lowered = 'var') then
      Index := Index + 1
    else if Words[Index] = '[' then
    begin
      while (Index < Limit) and (Words[Index] <> ']') do
        Index := Index + 1;
      Index := Index + 1;
    end
    else if (Lowered = 'class') or (Lowered = 'const') or (Lowered = 'type') then
      Index := AfterDirectives(AfterSemicolon(Index))
    else if (Lowered = 'procedure') or (Lowered = 'function') or (Lowered = 'constructor') or (Lowered = 'destructor') then
    begin
      if (Lowered = 'procedure') and (Lower(Index + 1) = 'mapping') then
        Found.HasMapping := True;
      Index := AfterDirectives(AfterSemicolon(Index));
    end
    else if Lowered = 'property' then
    begin
      if Visible and (Word(Index + 2) = ':') then
      begin
        Added := TMember.Create();
        Added.Name := Word(Index + 1);
        Added.Hidden := Hidden;
        Position := Index + 3;
        TypeText := '';
        while not IsStop(Lower(Position)) do
        begin
          TypeText := TypeText + Word(Position);
          Position := Position + 1;
        end;
        Added.TypeName := TypeText;
        while (Position < Limit) and (Words[Position] <> ';') do
        begin
          if Lower(Position) = 'read' then
            Added.Readable := True;
          if Lower(Position) = 'write' then
            Added.Writable := True;
          Position := Position + 1;
        end;
        if Added.Readable then
          Found.Members.Add(Added);
      end;
      Index := AfterDirectives(AfterSemicolon(Index));
    end
    else
    begin
      (* fields: A, B: Type; *)
      Names := TList<String>.Create();
      Position := Index;
      while (Position < Limit) and (Words[Position] <> ':') and (Words[Position] <> ';') do
      begin
        if Words[Position] <> ',' then
          Names.Add(Words[Position]);
        Position := Position + 1;
      end;
      if Word(Position) = ':' then
      begin
        TypeText := '';
        Position := Position + 1;
        while (Position < Limit) and (Words[Position] <> ';') do
        begin
          TypeText := TypeText + Words[Position];
          Position := Position + 1;
        end;
        if Visible then
          for Each := 0 to Names.Count - 1 do
          begin
            Added := TMember.Create();
            Added.Name := Names[Each];
            Added.TypeName := TypeText;
            Added.Readable := True;
            Added.Writable := True;
            Added.Hidden := Hidden;
            Found.Members.Add(Added);
          end;
      end;
      Index := Position + 1;
    end;
  end;
  Result := Limit;
end;

function IsName(const Text: string): Boolean;
begin
  Result := (Text <> '') and IsWordCode(Ord(Text[0])) and not ((Ord(Text[0]) >= 48) and (Ord(Text[0]) <= 57));
end;

(* The classes declared in the interface part of a source; '' or what is wrong. *)
function ReadSource(Source: TOrmSource; Classes: TList<TParsedClass>; Enums: TList<TParsedClass>): string;
var
  Reader: TReader;
  Index, Position: Int;
  Found: TParsedClass;
  OwnUnit: string;
begin
  Result := '';
  Reader := TReader.Create();
  Reader.Words := WordsOf(Source.Text);
  Reader.Limit := Reader.Words.Count;
  OwnUnit := '';
  for Index := 0 to Reader.Words.Count - 1 do
  begin
    if (OwnUnit = '') and (LowerCase(Reader.Words[Index]) = 'unit') and (Index + 1 < Reader.Words.Count) then
      OwnUnit := Reader.Words[Index + 1];
    if LowerCase(Reader.Words[Index]) = 'implementation' then
    begin
      Reader.Limit := Index;
      Break;
    end;
  end;
  if OwnUnit = '' then
    Exit(Source.FileName + ': not a unit (the descriptors must be able to use it)');
  Index := 0;
  while Index + 2 < Reader.Limit do
  begin
    { an enumerated type, in either form: TName = (a, b) and TName = enum a = ('A'), b end }
    if (Reader.Words[Index + 1] = '=') and IsName(Reader.Words[Index])
      and (((Reader.Words[Index + 2] = '(') and IsName(Reader.Word(Index + 3)))
        or ((Reader.Lower(Index + 2) = 'enum') and IsName(Reader.Word(Index + 3)))) then
    begin
      Found := TParsedClass.Create();
      Found.Name := Reader.Words[Index];
      Found.UnitName := OwnUnit;
      Enums.Add(Found);
      Index := Index + 3;
      Continue;
    end;
    if (Reader.Words[Index + 1] = '=') and (Reader.Lower(Index + 2) = 'class') and IsName(Reader.Words[Index])
      and (Reader.Word(Index + 3) <> ';') and (Reader.Lower(Index + 3) <> 'of') then
    begin
      Found := TParsedClass.Create();
      Found.Name := Reader.Words[Index];
      Found.UnitName := OwnUnit;
      Found.Members := TList<TMember>.Create();
      Position := Index + 3;
      while (Reader.Lower(Position) = 'abstract') or (Reader.Lower(Position) = 'sealed') do
        Position := Position + 1;
      if Reader.Word(Position) = '(' then
      begin
        Found.Parent := Reader.Word(Position + 1);
        while (Position < Reader.Limit) and (Reader.Words[Position] <> ')') do
          Position := Position + 1;
        Position := Position + 1;
      end;
      if Reader.Word(Position) = ';' then
        Index := Position + 1
      else
        Index := Reader.ReadBody(Found, Position);
      Classes.Add(Found);
    end
    else
      Index := Index + 1;
  end;
end;

function ClassNamed(Classes: TList<TParsedClass>; const Name: string): TParsedClass;
var
  Index: Int;
  Wanted: string;
begin
  Result := nil;
  Wanted := LowerCase(Name);
  for Index := 0 to Classes.Count - 1 do
    if LowerCase(Classes[Index].Name) = Wanted then
      Exit(Classes[Index]);
end;

function InheritsMapping(Classes: TList<TParsedClass>; Found: TParsedClass): Boolean;
var
  Steps: Int;
begin
  Result := False;
  Steps := 0;
  while (Found <> nil) and (Steps < 50) do
  begin
    if Found.HasMapping then
      Exit(True);
    Found := ClassNamed(Classes, Found.Parent);
    Steps := Steps + 1;
  end;
end;

(* The members of a class with those of its ancestors before; a redeclared one takes the place. *)
function AllMembers(Classes: TList<TParsedClass>; Found: TParsedClass; Depth: Int): TList<TMember>;
var
  Parent: TParsedClass;
  Index, Other, Place: Int;
begin
  Result := TList<TMember>.Create();
  Parent := ClassNamed(Classes, Found.Parent);
  if (Parent <> nil) and (Depth < 50) then
    Result := AllMembers(Classes, Parent, Depth + 1);
  for Index := 0 to Found.Members.Count - 1 do
  begin
    Place := -1;
    for Other := 0 to Result.Count - 1 do
      if LowerCase(Result[Other].Name) = LowerCase(Found.Members[Index].Name) then
        Place := Other;
    if Place >= 0 then
      Result[Place] := Found.Members[Index]
    else
      Result.Add(Found.Members[Index]);
  end;
end;

(* okInteger and the like for a type that goes in a column, '' for the others. *)
function KindWord(const TypeName: string): string;
var
  Lowered: string;
begin
  Lowered := LowerCase(TypeName);
  if Lowered = 'string' then
    Result := 'okText'
  else if (Lowered = 'int') or (Lowered = 'int64') or (Lowered = 'int32') or (Lowered = 'int16') or (Lowered = 'int8')
    or (Lowered = 'integer') or (Lowered = 'longint') or (Lowered = 'smallint') or (Lowered = 'shortint')
    or (Lowered = 'uint32') or (Lowered = 'uint16') or (Lowered = 'uint8') or (Lowered = 'byte') or (Lowered = 'word')
    or (Lowered = 'cardinal') then
    Result := 'okInteger'
  else if Lowered = 'boolean' then
    Result := 'okBoolean'
  else if (Lowered = 'float64') or (Lowered = 'double') then
    Result := 'okFloat'
  else if Lowered = 'tdate' then
    Result := 'okDate'
  else if Lowered = 'ttime' then
    Result := 'okTime'
  else if Lowered = 'tdatetime' then
    Result := 'okDateTime'
  else if Lowered = 'tinstant' then
    Result := 'okInstant'
  else
    Result := '';
end;

(* TBook for TList<TBook> (also written with its unit), '' for anything else. *)
function ListItem(const TypeName: string): string;
var
  Lowered: string;
  Open: Int;
begin
  Result := '';
  Lowered := LowerCase(TypeName);
  Open := Pos('<', Lowered);
  if (Open < 0) or not EndsStr('>', Lowered) then
    Exit;
  if (Copy(Lowered, 0, Open) <> 'tlist') and not EndsStr('.tlist', Copy(Lowered, 0, Open)) then
    Exit;
  Result := Copy(TypeName, Open + 1, Length(TypeName) - Open - 2);
end;

function TrueOrFalse(Flag: Boolean): string;
begin
  if Flag then
    Result := 'True'
  else
    Result := 'False';
end;

function DescriptorName(Found: TParsedClass): string;
begin
  Result := Found.Name + 'Orm';
end;

(* The linked class of a member (object or list item) if it is among the described ones. *)
function LinkedClass(Described: TList<TParsedClass>; Member: TMember; out IsList: Boolean): TParsedClass;
var
  Item: string;
begin
  Item := ListItem(Member.TypeName);
  IsList := Item <> '';
  if IsList then
    Result := ClassNamed(Described, Item)
  else
    Result := ClassNamed(Described, Member.TypeName);
end;

function ValueOf(const Kind, Expression: string): string;
begin
  if Kind = 'okInteger' then
    Result := 'OrmInteger(' + Expression + ')'
  else if Kind = 'okBoolean' then
    Result := 'OrmBoolean(' + Expression + ')'
  else if Kind = 'okFloat' then
    Result := 'OrmFloat(' + Expression + ')'
  else if Kind = 'okText' then
    Result := 'OrmText(' + Expression + ')'
  else if Kind = 'okDate' then
    Result := 'OrmDate(' + Expression + ')'
  else if Kind = 'okTime' then
    Result := 'OrmTime(' + Expression + ')'
  else if Kind = 'okDateTime' then
    Result := 'OrmDateTime(' + Expression + ')'
  else
    Result := 'OrmInstant(' + Expression + ')';
end;

function FromValue(const Kind, TypeName: string): string;
begin
  if Kind = 'okInteger' then
  begin
    if LowerCase(TypeName) = 'int64' then
      Result := 'Value.IntValue'
    else
      Result := TypeName + '(Value.IntValue)';
  end
  else if Kind = 'okBoolean' then
    Result := 'Value.IntValue <> 0'
  else if Kind = 'okFloat' then
    Result := 'Value.FloatValue'
  else if Kind = 'okText' then
    Result := 'Value.Text'
  else if Kind = 'okDate' then
    Result := 'Value.Date'
  else if Kind = 'okTime' then
    Result := 'Value.Time'
  else if Kind = 'okDateTime' then
    Result := 'Value.DateTime'
  else
    Result := 'Value.Instant';
end;

function Heading(Found: TParsedClass): string;
begin
  Result := '  ' + DescriptorName(Found) + ' = class(TOrmClass)' + LineEnd
    + '  public' + LineEnd
    + '    constructor Create;' + LineEnd
    + '    function TypeName: string; override;' + LineEnd
    + '    function NewObject: TObject; override;' + LineEnd
    + '    procedure Declare(Entity: TObject; Into: TOrmMapping); override;' + LineEnd
    + '    function Load(Entity: TObject; Found: TOrmProperty): TOrmValue; override;' + LineEnd
    + '    procedure Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue); override;' + LineEnd
    + '    function Child(Entity: TObject; const Name: string): TObject; override;' + LineEnd
    + '    procedure SetChild(Entity: TObject; const Name: string; Value: TObject); override;' + LineEnd
    + '    function ItemCount(Entity: TObject; const Name: string): Int; override;' + LineEnd
    + '    function Item(Entity: TObject; const Name: string; Index: Int): TObject; override;' + LineEnd
    + '    procedure AddItem(Entity: TObject; const Name: string; Value: TObject); override;' + LineEnd
    + '  end;' + LineEnd;
end;

function Method(Found: TParsedClass; const Signature, Locals, Body: string): string;
var
  Opening: string;
begin
  Opening := Signature;
  Opening := ReplaceAll(Opening, '%', DescriptorName(Found) + '.');
  Result := Opening + LineEnd;
  if Locals <> '' then
    Result := Result + 'var' + LineEnd + Locals;
  Result := Result + 'begin' + LineEnd + Body + 'end;' + LineEnd + LineEnd;
end;

function Body(Classes, Described, Enums: TList<TParsedClass>; Found: TParsedClass; WithMapping: Boolean;
  Units: TList<String>): string;
var
  Enum: TParsedClass;
  EnumLocals, EnumVar: string;
  Members: TList<TMember>;
  Member: TMember;
  Linked: TParsedClass;
  Index: Int;
  IsList: Boolean;
  Kind, Given, Cast, Lowered: string;
  Creates, Loads, Stores, Children, SetChildren, Counts, Items, Adds: string;
begin
  Members := AllMembers(Classes, Found, 0);
  Given := '  Given: ' + Found.Name + ';' + LineEnd;
  Cast := '  Given := ' + Found.Name + '(Entity);' + LineEnd;
  Creates := '  inherited Create();' + LineEnd;
  Loads := '';
  Stores := '';
  Children := '';
  SetChildren := '';
  Counts := '';
  Items := '';
  Adds := '';
  EnumLocals := '';
  for Index := 0 to Members.Count - 1 do
  begin
    Member := Members[Index];
    Lowered := LowerCase(Member.Name);
    Kind := KindWord(Member.TypeName);
    Enum := ClassNamed(Enums, Member.TypeName);
    if Enum <> nil then
    begin
      { name and number together out; a text or a number back in, checked against the type }
      if Units.IndexOf(Enum.UnitName) < 0 then
        Units.Add(Enum.UnitName);
      EnumVar := 'Enum' + Member.Name;
      Creates := Creates + '  AddProperty(' + Chr(39) + Member.Name + Chr(39) + ', okEnum, ' + TrueOrFalse(Member.Writable)
        + ', ' + TrueOrFalse(Member.Hidden) + ');' + LineEnd;
      Loads := Loads + '  if Found.LowerName = ' + Chr(39) + Lowered + Chr(39) + ' then' + LineEnd
        + '    Exit(OrmEnum(' + Enum.Name + '.NameOf(Given.' + Member.Name + '), Ord(Given.' + Member.Name + ')));' + LineEnd;
      if Member.Writable then
      begin
        EnumLocals := EnumLocals + '  ' + EnumVar + ': ' + Enum.Name + ';' + LineEnd;
        Stores := Stores + '  if Found.LowerName = ' + Chr(39) + Lowered + Chr(39) + ' then' + LineEnd
          + '  begin' + LineEnd
          + '    ' + EnumVar + ' := Low(' + Enum.Name + ');' + LineEnd
          + '    if Value.Kind = okInteger then' + LineEnd
          + '    begin' + LineEnd
          + '      if ' + Enum.Name + '.NameOf(' + Enum.Name + '(Value.IntValue)) <> ' + Chr(39) + Chr(39) + ' then' + LineEnd
          + '        ' + EnumVar + ' := ' + Enum.Name + '(Value.IntValue)' + LineEnd
          + '      else if Value.IntValue <> 0 then' + LineEnd
          + '        raise OrmEnumRefused(' + Chr(39) + Found.Name + Chr(39) + ', ' + Chr(39) + Member.Name + Chr(39)
          + ', IntToStr(Value.IntValue));' + LineEnd
          + '    end' + LineEnd
          + '    else if (Value.Text <> ' + Chr(39) + Chr(39) + ') and not ' + Enum.Name + '.TryFromName(Value.Text, ' + EnumVar + ') then' + LineEnd
          + '      raise OrmEnumRefused(' + Chr(39) + Found.Name + Chr(39) + ', ' + Chr(39) + Member.Name + Chr(39) + ', Value.Text);' + LineEnd
          + '    Given.' + Member.Name + ' := ' + EnumVar + ';' + LineEnd
          + '  end;' + LineEnd;
      end;
      Continue;
    end;
    if Kind <> '' then
    begin
      Creates := Creates + '  AddProperty(' + Chr(39) + Member.Name + Chr(39) + ', ' + Kind + ', ' + TrueOrFalse(Member.Writable)
        + ', ' + TrueOrFalse(Member.Hidden) + ');' + LineEnd;
      Loads := Loads + '  if Found.LowerName = ' + Chr(39) + Lowered + Chr(39) + ' then' + LineEnd
        + '    Exit(' + ValueOf(Kind, 'Given.' + Member.Name) + ');' + LineEnd;
      if Member.Writable then
        Stores := Stores + '  if Found.LowerName = ' + Chr(39) + Lowered + Chr(39) + ' then' + LineEnd
          + '    Given.' + Member.Name + ' := ' + FromValue(Kind, Member.TypeName) + ';' + LineEnd;
      Continue;
    end;
    Linked := LinkedClass(Described, Member, IsList);
    if Linked = nil then
      Continue;
    Creates := Creates + '  AddNested(' + Chr(39) + Member.Name + Chr(39) + ', ' + Chr(39) + Linked.Name + Chr(39) + ', '
      + TrueOrFalse(IsList) + ', ' + TrueOrFalse(Member.Writable) + ', ' + TrueOrFalse(Member.Hidden) + ');' + LineEnd;
    if not IsList then
    begin
      Children := Children + '  if Name = ' + Chr(39) + Lowered + Chr(39) + ' then' + LineEnd
        + '    Result := Given.' + Member.Name + ';' + LineEnd;
      if Member.Writable then
        SetChildren := SetChildren + '  if Name = ' + Chr(39) + Lowered + Chr(39) + ' then' + LineEnd
          + '    Given.' + Member.Name + ' := ' + Linked.Name + '(Value);' + LineEnd;
      Continue;
    end;
    Counts := Counts + '  if (Name = ' + Chr(39) + Lowered + Chr(39) + ') and (Given.' + Member.Name + ' <> nil) then' + LineEnd
      + '    Result := Given.' + Member.Name + '.Count;' + LineEnd;
    Items := Items + '  if Name = ' + Chr(39) + Lowered + Chr(39) + ' then' + LineEnd
      + '    Result := Given.' + Member.Name + '[Index];' + LineEnd;
    Adds := Adds + '  if Name = ' + Chr(39) + Lowered + Chr(39) + ' then' + LineEnd + '  begin' + LineEnd;
    if Member.Writable then
      Adds := Adds + '    if Given.' + Member.Name + ' = nil then' + LineEnd
        + '      Given.' + Member.Name + ' := TList<' + Linked.Name + '>.Create();' + LineEnd;
    Adds := Adds + '    Given.' + Member.Name + '.Add(' + Linked.Name + '(Value));' + LineEnd + '  end;' + LineEnd;
  end;
  Result := Method(Found, 'constructor %Create;', '', Creates)
    + Method(Found, 'function %TypeName: string;', '', '  Result := ' + Chr(39) + Found.Name + Chr(39) + ';' + LineEnd)
    + Method(Found, 'function %NewObject: TObject;', '', '  Result := ' + Found.Name + '.Create();' + LineEnd);
  if WithMapping then
    Result := Result + Method(Found, 'procedure %Declare(Entity: TObject; Into: TOrmMapping);', '',
      '  ' + Found.Name + '(Entity).Mapping(Into);' + LineEnd)
  else
    Result := Result + Method(Found, 'procedure %Declare(Entity: TObject; Into: TOrmMapping);', '', '');
  Result := Result
    + Method(Found, 'function %Load(Entity: TObject; Found: TOrmProperty): TOrmValue;', Given,
      Cast + Loads + '  Result := OrmText(' + Chr(39) + Chr(39) + ');' + LineEnd)
    + Method(Found, 'procedure %Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue);', Given + EnumLocals, Cast + Stores)
    + Method(Found, 'function %Child(Entity: TObject; const Name: string): TObject;', Given,
      Cast + '  Result := nil;' + LineEnd + Children)
    + Method(Found, 'procedure %SetChild(Entity: TObject; const Name: string; Value: TObject);', Given, Cast + SetChildren)
    + Method(Found, 'function %ItemCount(Entity: TObject; const Name: string): Int;', Given,
      Cast + '  Result := 0;' + LineEnd + Counts)
    + Method(Found, 'function %Item(Entity: TObject; const Name: string; Index: Int): TObject;', Given,
      Cast + '  Result := nil;' + LineEnd + Items)
    + Method(Found, 'procedure %AddItem(Entity: TObject; const Name: string; Value: TObject);', Given, Cast + Adds);
end;

function OrmGenerateDescriptors(Sources: TList<TOrmSource>; const UnitName: string; All: Boolean;
  out Output, Problem: string): Boolean;
var
  Classes, Described, Enums: TList<TParsedClass>;
  Units: TList<String>;
  Index, Other: Int;
  Found: TParsedClass;
  Names, Types, Bodies, Registered, UsedUnits: string;
begin
  Result := False;
  Output := '';
  Problem := '';
  Classes := TList<TParsedClass>.Create();
  Enums := TList<TParsedClass>.Create();
  for Index := 0 to Sources.Count - 1 do
  begin
    Problem := ReadSource(Sources[Index], Classes, Enums);
    if Problem <> '' then
      Exit;
  end;
  for Index := 0 to Classes.Count - 1 do
    for Other := Index + 1 to Classes.Count - 1 do
      if LowerCase(Classes[Index].Name) = LowerCase(Classes[Other].Name) then
      begin
        Problem := 'the class ' + Classes[Index].Name + ' is declared twice (units ' + Classes[Index].UnitName + ' and '
          + Classes[Other].UnitName + ')';
        Exit;
      end;
  Described := TList<TParsedClass>.Create();
  for Index := 0 to Classes.Count - 1 do
    if All or InheritsMapping(Classes, Classes[Index]) then
      Described.Add(Classes[Index]);
  if Described.Count = 0 then
  begin
    Problem := 'no class to describe in the given units: a mapped class has a method «procedure Mapping(Into: TOrmMapping)»';
    Exit;
  end;
  Units := TList<String>.Create();
  Names := '';
  Types := '';
  Bodies := '';
  Registered := '';
  for Index := 0 to Described.Count - 1 do
  begin
    Found := Described[Index];
    if Units.IndexOf(Found.UnitName) < 0 then
      Units.Add(Found.UnitName);
    if Index > 0 then
    begin
      Names := Names + ', ';
      Types := Types + LineEnd;
    end;
    Names := Names + Found.Name;
    Types := Types + Heading(Found);
    Bodies := Bodies + Body(Classes, Described, Enums, Found, InheritsMapping(Classes, Found), Units);
    Registered := Registered + '  OrmClasses().Add(' + DescriptorName(Found) + '.Create());' + LineEnd;
  end;
  { Blaise (v0.18 snapshot) miscompiles the names of an enumeration when they are asked from a
    unit whose name has a dot: the descriptors of a class with an enumerated property go in a
    unit with a plain name }
  if (Pos('.', UnitName) >= 0) and (Pos('OrmEnum(', Bodies) >= 0) then
  begin
    Problem := 'the unit ' + UnitName + ' has a dot in its name and a described class has an enumerated property: '
      + 'the Blaise compiler gets the names of an enumeration wrong in such a unit; give the unit a name without dots';
    Exit;
  end;
  UsedUnits := '';
  for Index := 0 to Units.Count - 1 do
    UsedUnits := UsedUnits + ', ' + Units[Index];
  Output := '(* Written by the pasbernate generator: do not edit, run it again.' + LineEnd
    + '   Descriptors of: ' + Names + '. *)' + LineEnd
    + 'unit ' + UnitName + ';' + LineEnd + LineEnd
    + 'interface' + LineEnd + LineEnd
    + 'uses' + LineEnd
    + '  SysUtils, Generics.Collections, DateUtils, pasbernate.mapping, pasbernate.meta, pasbernate.faults' + UsedUnits + ';' + LineEnd + LineEnd
    + 'type' + LineEnd + Types + LineEnd
    + 'implementation' + LineEnd + LineEnd
    + Bodies
    + 'initialization' + LineEnd + Registered + LineEnd
    + 'end.' + LineEnd;
  Result := True;
end;

end.
