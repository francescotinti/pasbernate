{ What the core of the ORM (pasbernate.core) asks of its host, and nothing else: it is the
  boundary of the library. Three things.

  - The values (TOrmValue) and the types of the properties (TOrmKind).
  - The descriptor of a class (TOrmClass): which properties it has, how they are read and
    written, how an object is created, which objects and lists it contains. Blaise has no
    reflection: it is implemented by whoever can describe the classes (the host, by hand or
    with generated code).
  - The door to the database (TOrmDatabase): one statement at a time, parameters by name,
    reading of the current row (typically the database session of one unit of work).

  No dependencies on the host. }
unit pasbernate.meta;

interface

uses
  SysUtils, Generics.Collections, DateUtils, pasbernate.mapping;

type
  { okEnum: a property of an enumerated type. Its value carries the name (Text) and the number
    (IntValue) together; it is stored as one or the other, through a converter. }
  TOrmKind = (okText, okInteger, okBoolean, okFloat, okDate, okTime, okDateTime, okInstant, okOther, okEnum);

  { The value of a property: the field of its Kind applies (a Boolean is in IntValue, 0 or 1). }
  TOrmValue = record
    Kind: TOrmKind;
    IntValue: Int64;
    FloatValue: Float64;
    Text: string;
    Date: TDate;
    Time: TTime;
    DateTime: TDateTime;
    Instant: TInstant;
  end;

  TOrmClass = class;
  TOrmProperty = class;

  { Between a property and its column, when the two are not of the same type (JPA's
    AttributeConverter). Declared with Mapping.Convert. ColumnKind is one of the simple kinds;
    ToColumn receives the value of the property, ToProperty the value read from the column (a
    NULL column arrives as zero or the empty text). Declared is the property of the class, for the
    messages. A converter keeps no state of its own: one serves every object. }
  TOrmConverter = class
  public
    function ColumnKind: TOrmKind; virtual; abstract;
    function ToColumn(Declared: TOrmProperty; const Value: TOrmValue): TOrmValue; virtual; abstract;
    function ToProperty(Declared: TOrmProperty; const Value: TOrmValue): TOrmValue; virtual; abstract;
  end;

  { The two forms of an enumeration: the name of the value in a text column, its number in an
    integer one. The descriptor gives name and number together (OrmEnum) and receives back a text
    or an integer, which it turns into the value (or refuses: OrmEnumRefused). }
  TOrmEnumByName = class(TOrmConverter)
  public
    function ColumnKind: TOrmKind; override;
    function ToColumn(Declared: TOrmProperty; const Value: TOrmValue): TOrmValue; override;
    function ToProperty(Declared: TOrmProperty; const Value: TOrmValue): TOrmValue; override;
  end;

  TOrmEnumByNumber = class(TOrmConverter)
  public
    function ColumnKind: TOrmKind; override;
    function ToColumn(Declared: TOrmProperty; const Value: TOrmValue): TOrmValue; override;
    function ToProperty(Declared: TOrmProperty; const Value: TOrmValue): TOrmValue; override;
  end;

  { A property of a simple type. }
  TOrmProperty = class
  public
    Name, LowerName: string;
    Kind: TOrmKind;
    Writable: Boolean;
    { stored but not shown by the host (e.g. a property of the public section) }
    Hidden: Boolean;
    Owner: TOrmClass;
    { A converted property as the table sees it: Kind is the kind of the column, Source the
      property of the class, Converter what stands between the two. Both nil for a property of
      the descriptor itself. OrmLoad and OrmStore go through the converter. }
    Source: TOrmProperty;
    Converter: TOrmConverter;
  end;

  { A property that is another object, or a list of objects. }
  TOrmNested = class
  public
    Name, LowerName, TypeName: string;
    IsList, Writable, Hidden: Boolean;
  end;

  { The descriptor of a class. The names passed to Child, SetChild, ItemCount, Item, AddItem are
    in lowercase. }
  TOrmClass = class
  public
    Properties: TList<TOrmProperty>;
    Nested: TList<TOrmNested>;
    { Creates the two lists, empty. }
    constructor Create;
    { For whoever writes a descriptor: one more property, one more linked object or list. }
    procedure AddProperty(const Name: string; Kind: TOrmKind; Writable, Hidden: Boolean);
    procedure AddNested(const Name, TypeName: string; IsList, Writable, Hidden: Boolean);
    function TypeName: string; virtual; abstract;
    function NewObject: TObject; virtual; abstract;
    { What the class itself declares about how it is stored in a table (its Mapping method). }
    procedure Declare(Entity: TObject; Into: TOrmMapping); virtual; abstract;
    function Load(Entity: TObject; Found: TOrmProperty): TOrmValue; virtual; abstract;
    procedure Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue); virtual; abstract;
    function Child(Entity: TObject; const Name: string): TObject; virtual; abstract;
    procedure SetChild(Entity: TObject; const Name: string; Value: TObject); virtual; abstract;
    function ItemCount(Entity: TObject; const Name: string): Int; virtual; abstract;
    function Item(Entity: TObject; const Name: string; Index: Int): TObject; virtual; abstract;
    procedure AddItem(Entity: TObject; const Name: string; Value: TObject); virtual; abstract;
    { nil if there is none; case-insensitive }
    function PropertyNamed(const Name: string): TOrmProperty;
  end;

  { Whoever knows the classes: by name (case-insensitive). }
  TOrmRegistry = class
  public
    function Find(const TypeName: string): TOrmClass; virtual; abstract;
  end;

  { The classes in a list: what a program with no registry of its own uses. Fill it at start-up
    (the units written by the generator do it in their initialization), then only read it. }
  TOrmClassList = class(TOrmRegistry)
  private
    FByName: TDictionary<string, TOrmClass>;
  public
    constructor Create;
    procedure Add(Described: TOrmClass);
    function Find(const TypeName: string): TOrmClass; override;
  end;

  TOrmDialect = (odSqlite, odPostgres, odMysql);

  { The door to the database: one main statement at a time (Prepare replaces it), parameters
    by name, the current row. Database is the name of one of the host's databases. }
  TOrmDatabase = class
  public
    procedure Prepare(const Database, Sql: string); virtual; abstract;
    procedure ParamInteger(const Name: string; Value: Int64); virtual; abstract;
    procedure ParamFloat(const Name: string; Value: Float64); virtual; abstract;
    procedure ParamBoolean(const Name: string; Value: Boolean); virtual; abstract;
    procedure ParamText(const Name, Value: string); virtual; abstract;
    procedure ParamNull(const Name: string); virtual; abstract;
    procedure ParamDate(const Name: string; const Value: TDate); virtual; abstract;
    procedure ParamTime(const Name: string; const Value: TTime); virtual; abstract;
    procedure ParamDateTime(const Name: string; const Value: TDateTime); virtual; abstract;
    procedure ParamInstant(const Name: string; const Value: TInstant); virtual; abstract;
    { Executes a statement that reads no rows: how many it touched. }
    function Execute: Int; virtual; abstract;
    { True if there is no current row (the first call executes the statement). }
    function EOF: Boolean; virtual; abstract;
    procedure Next; virtual; abstract;
    function FieldInt(const Column: string): Int64; virtual; abstract;
    { The column of the current row as a value of that type. False if it is NULL. }
    function Read(const Column: string; Kind: TOrmKind; out Value: TOrmValue): Boolean; virtual; abstract;
    function LastId(const Database: string): Int64; virtual; abstract;
    function InTransaction(const Database: string): Boolean; virtual; abstract;
    function Dialect(const Database: string): TOrmDialect; virtual; abstract;
    { If E comes from the database it raises another one, in the form the host gives to data
      errors; otherwise it does nothing, and the caller re-raises. }
    procedure Translate(E: Exception); virtual; abstract;
    { Raises the "row not found" error, in the form the host uses. }
    procedure NotFound(const Text: string); virtual; abstract;
    { Raises the "someone else wrote this row first" error (a version that no longer matches), in
      the form the host uses. }
    procedure Stale(const Text: string); virtual; abstract;
    { What the core keeps for the lifetime of this database session (the entity session):
      nil until it attaches it. }
    function Attached: TObject; virtual; abstract;
    procedure Attach(Value: TObject); virtual; abstract;
  end;

function OrmInteger(Number: Int64): TOrmValue;
function OrmFloat(Number: Float64): TOrmValue;
function OrmBoolean(Flag: Boolean): TOrmValue;
function OrmText(const Text: string): TOrmValue;
{ The value of an enumerated property, for a descriptor: OrmEnum(TState.NameOf(V), Ord(V)). }
function OrmEnum(const Name: string; Number: Int64): TOrmValue;
{ The property as the table sees it through Converter (see TOrmProperty.Source). }
function OrmConverted(Source: TOrmProperty; Converter: TOrmConverter): TOrmProperty;
function OrmDate(const Value: TDate): TOrmValue;
function OrmTime(const Value: TTime): TOrmValue;
function OrmDateTime(const Value: TDateTime): TOrmValue;
function OrmInstant(const Value: TInstant): TOrmValue;

{ Whoever knows the classes: the host says it once. }
procedure OrmUseRegistry(Registry: TOrmRegistry);
{ The list used when the host gives no registry of its own. }
function OrmClasses: TOrmClassList;
{ nil if nobody describes it. }
function OrmClassNamed(const TypeName: string): TOrmClass;
function OrmLoad(Entity: TObject; Found: TOrmProperty): TOrmValue;
procedure OrmStore(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue);

implementation

var
  GRegistry: TOrmRegistry;
  GClasses: TOrmClassList;

constructor TOrmClass.Create;
begin
  Properties := TList<TOrmProperty>.Create();
  Nested := TList<TOrmNested>.Create();
end;

procedure TOrmClass.AddProperty(const Name: string; Kind: TOrmKind; Writable, Hidden: Boolean);
var
  Added: TOrmProperty;
begin
  Added := TOrmProperty.Create();
  Added.Name := Name;
  Added.LowerName := LowerCase(Name);
  Added.Kind := Kind;
  Added.Writable := Writable;
  Added.Hidden := Hidden;
  Added.Owner := Self;
  Properties.Add(Added);
end;

procedure TOrmClass.AddNested(const Name, TypeName: string; IsList, Writable, Hidden: Boolean);
var
  Added: TOrmNested;
begin
  Added := TOrmNested.Create();
  Added.Name := Name;
  Added.LowerName := LowerCase(Name);
  Added.TypeName := TypeName;
  Added.IsList := IsList;
  Added.Writable := Writable;
  Added.Hidden := Hidden;
  Nested.Add(Added);
end;

constructor TOrmClassList.Create;
begin
  FByName := TDictionary<string, TOrmClass>.Create();
end;

procedure TOrmClassList.Add(Described: TOrmClass);
begin
  FByName[LowerCase(Described.TypeName())] := Described;
end;

function TOrmClassList.Find(const TypeName: string): TOrmClass;
begin
  Result := nil;
  if not FByName.TryGetValue(LowerCase(TypeName), Result) then
    Result := nil;
end;

function OrmClasses: TOrmClassList;
begin
  if GClasses = nil then
    GClasses := TOrmClassList.Create();
  Result := GClasses;
end;

function TOrmClass.PropertyNamed(const Name: string): TOrmProperty;
var
  Index: Int;
  Lower: string;
begin
  Result := nil;
  Lower := LowerCase(Name);
  for Index := 0 to Properties.Count - 1 do
    if Properties[Index].LowerName = Lower then
      Exit(Properties[Index]);
end;

function Plain(Kind: TOrmKind): TOrmValue;
begin
  Result.Kind := Kind;
  Result.IntValue := 0;
  Result.FloatValue := 0.0;
  Result.Text := '';
end;

function OrmInteger(Number: Int64): TOrmValue;
begin
  Result := Plain(okInteger);
  Result.IntValue := Number;
end;

function OrmFloat(Number: Float64): TOrmValue;
begin
  Result := Plain(okFloat);
  Result.FloatValue := Number;
end;

function OrmBoolean(Flag: Boolean): TOrmValue;
begin
  Result := Plain(okBoolean);
  if Flag then
    Result.IntValue := 1;
end;

function OrmText(const Text: string): TOrmValue;
begin
  Result := Plain(okText);
  Result.Text := Text;
end;

function OrmDate(const Value: TDate): TOrmValue;
begin
  Result := Plain(okDate);
  Result.Date := Value;
end;

function OrmTime(const Value: TTime): TOrmValue;
begin
  Result := Plain(okTime);
  Result.Time := Value;
end;

function OrmDateTime(const Value: TDateTime): TOrmValue;
begin
  Result := Plain(okDateTime);
  Result.DateTime := Value;
end;

function OrmInstant(const Value: TInstant): TOrmValue;
begin
  Result := Plain(okInstant);
  Result.Instant := Value;
end;

procedure OrmUseRegistry(Registry: TOrmRegistry);
begin
  GRegistry := Registry;
end;

function OrmClassNamed(const TypeName: string): TOrmClass;
begin
  if GRegistry <> nil then
    Result := GRegistry.Find(TypeName)
  else
    Result := OrmClasses().Find(TypeName);
end;

function OrmLoad(Entity: TObject; Found: TOrmProperty): TOrmValue;
begin
  if Found.Converter = nil then
    Result := Found.Owner.Load(Entity, Found)
  else
    Result := Found.Converter.ToColumn(Found.Source, Found.Owner.Load(Entity, Found.Source));
end;

procedure OrmStore(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue);
begin
  if Found.Converter = nil then
    Found.Owner.Store(Entity, Found, Value)
  else
    Found.Owner.Store(Entity, Found.Source, Found.Converter.ToProperty(Found.Source, Value));
end;

function OrmEnum(const Name: string; Number: Int64): TOrmValue;
begin
  Result := Plain(okEnum);
  Result.Text := Name;
  Result.IntValue := Number;
end;

function OrmConverted(Source: TOrmProperty; Converter: TOrmConverter): TOrmProperty;
begin
  Result := TOrmProperty.Create();
  Result.Name := Source.Name;
  Result.LowerName := Source.LowerName;
  Result.Kind := Converter.ColumnKind();
  Result.Writable := Source.Writable;
  Result.Hidden := Source.Hidden;
  Result.Owner := Source.Owner;
  Result.Source := Source;
  Result.Converter := Converter;
end;

function TOrmEnumByName.ColumnKind: TOrmKind;
begin
  Result := okText;
end;

function TOrmEnumByName.ToColumn(Declared: TOrmProperty; const Value: TOrmValue): TOrmValue;
begin
  Result := OrmText(Value.Text);
end;

function TOrmEnumByName.ToProperty(Declared: TOrmProperty; const Value: TOrmValue): TOrmValue;
begin
  Result := OrmText(Value.Text);
end;

function TOrmEnumByNumber.ColumnKind: TOrmKind;
begin
  Result := okInteger;
end;

function TOrmEnumByNumber.ToColumn(Declared: TOrmProperty; const Value: TOrmValue): TOrmValue;
begin
  Result := OrmInteger(Value.IntValue);
end;

function TOrmEnumByNumber.ToProperty(Declared: TOrmProperty; const Value: TOrmValue): TOrmValue;
begin
  Result := OrmInteger(Value.IntValue);
end;

end.
