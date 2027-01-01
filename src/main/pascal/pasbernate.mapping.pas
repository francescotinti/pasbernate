(* How a class is stored in a table, declared once: in the class itself (its Mapping method) or by
   the host at startup (OrmDeclareMapping), which can change without recompiling the class.

   A TOrmMapping tells the table, the database, the property that is the key, and for the
   properties that do not follow the rule the name of the column. The rule: every writable
   property, published or of the public section, is a column, with its name in lowercase and an
   underscore before every capital letter inside the word (PriceCents, price_cents). With
   OnlyListed the other rule applies, that of Hibernate's hbm files: only the key and the
   properties the mapping lists are columns. It is read by pasbernate.core.pas.

   The mappings declared by the host are kept in a registry by class name, written at startup
   and then only read. No dependencies.

   Associations (Reference, Children) only tell how two classes are linked: loading them is up to
   the DAO, when it is asked to. *)
unit pasbernate.mapping;

interface

uses
  SysUtils, StrUtils, Generics.Collections, pasbernate.faults;

type
  { A declared association: a property that is another object (Reference) or a list of
    objects (Children), and the property that is the link. }
  TOrmAssociation = class
  public
    PropertyName, By, OrderBy: string;
    IsList: Boolean;
    { many to many: the table in the middle, its column with the key of this class and the one
      with the key of the other ('' for the other associations) }
    Through, OwnColumn, OtherColumn: string;
    { '' | 'save' | 'all' }
    Cascade: string;
    Orphans: Boolean;
  end;

  TOrmMapping = class
  private
    FAssociations: TList<TOrmAssociation>;
    procedure Associate(const PropertyName, By, OrderBy: string; IsList: Boolean);
    FTable, FDatabase, FKey, FVersion: string;
    FOnlyListed, FReadOnly: Boolean;
    FBooleans, FTrueTexts, FFalseTexts: TList<String>;
    { the properties with a converter: the name, the converter (nil for the two forms of an
      enumeration) and the form ('name', 'number', '' with a converter) }
    FConverted, FEnumForms: TList<String>;
    FConverters: TList<TObject>;
    function IndexOfConverted(const Name: string): Int;
    procedure SetConverted(const PropertyName, Form: string; Converter: TObject);
    FFormulaNames, FFormulaTexts: TList<String>;
    { what only the schema uses: the texts with a length, and it; the columns that refuse NULL,
      those that refuse the same value twice; the links whose column has a foreign key }
    FLengthNames: TList<String>;
    FLengths: TList<Int>;
    FNotNull, FUnique, FForeignKeys: TList<String>;
    FWhere: string;
    function IndexOfBoolean(const Name: string): Int;
    FProperties, FColumns, FSkipped, FEmptyIsNull: TList<String>;
    FQueryNames, FQueryTexts: TList<String>;
    function IndexOfProperty(const Name: string): Int;
  public
    constructor Create;
    { The table: without it, the class is not an entity. }
    procedure Table(const Name: string);
    { The name of the database among those of the host. }
    procedure Database(const Name: string);
    { The property that is the key: an integer. Without it, "Id". }
    procedure Key(const PropertyName: string);
    { A property and its column; without ColumnName the column has the name given by the rule
      (useful to list the property when OnlyListed applies). }
    { The property that counts the writes of the row: an integer. Every write of the row (Update,
      Flush, Remove) asks that the row still has the number that was read, and adds one; if
      someone else wrote in the meantime the write fails as "stale". The number read is the one in
      the object for a detached object, the one the session read for a managed one (a number
      written by hand there is ignored). It is Hibernate's @Version. }
    procedure Version(const PropertyName: string);
    { '' if no version is declared. }
    function VersionName: string;
    procedure Column(const PropertyName: string; const ColumnName: string = '');
    { The rows of this class are only read: Save, Update, Delete, Persist and Remove are refused,
      and the session never writes what changes in such an object. For a class that shows a part
      of a table, or a view. It is Hibernate's mutable="false" (@Immutable). }
    procedure ReadOnly;
    function IsReadOnly: Boolean;
    { A Boolean property stored as text: BooleanAs('Active', 'Y', 'N'). A text that is neither
      reads as false. It is Hibernate's yes_no / true_false type. }
    procedure BooleanAs(const PropertyName, TrueText, FalseText: string);
    { A converter between a property and its column (JPA's AttributeConverter): the property has
      one type in the class and another in the table. Converter is a TOrmConverter (unit
      pasbernate.meta). From there on the library sees the column: conditions, orders and queries
      on the property are written with the values of the column.
        Into.Convert('WeightGrams', TGramsAsKilograms.Create()); }
    procedure Convert(const PropertyName: string; Converter: TObject);
    { A property of an enumerated type is stored as the name of its value (the default: a text
      column) or as its number (an integer column). JPA's @Enumerated(STRING) and (ORDINAL). }
    procedure EnumByName(const PropertyName: string);
    procedure EnumByNumber(const PropertyName: string);
    { nil if the property has no converter of its own; 'name', 'number' or '' for EnumFormOf. }
    function ConverterOf(const PropertyName: string): TObject;
    function EnumFormOf(const PropertyName: string): string;
    function ConvertedNames: TList<String>;
    (* A computed property (Hibernate's @Formula): it has no column, the database computes it at
       every read from this piece of SQL, and it is never written. The columns of the class's own
       table are written as {alias}.column; a parameter (:today) takes the value the unit of work
       was given (Dao.FormulaDate('today', …)). It can be used in conditions and in orders.
         Into.Formula('PriceNow', 'case when :today between {alias}.sale_from and {alias}.sale_to
           then {alias}.sale_price else {alias}.price end'); *)
    procedure Formula(const PropertyName, Sql: string);
    (* A fixed filter (Hibernate's @Where): a condition every read of the class carries, so that
       the rows it leaves out do not exist for the class: by key, in searches and queries, as a
       linked object, as an item of a list. It is written in the query language, on the
       properties of the class alone, and checked when the mapping is read; a value is a whole
       number, true or false, anything else a parameter given once for the unit of work, like
       those of the formulas.
         Into.Where('OnSale = true and Price >= :least');
       It does not touch what is written: a row can be saved that the class will not find. Two
       classes on the same table, one with the filter and one without, see the part and the whole. *)
    procedure Where(const Sql: string);
    function WhereText: string;
    { '' if the property is a column. Case-insensitive. }
    function FormulaOf(const PropertyName: string): string;
    function FormulaNames: TList<String>;
    { '' if the property is not stored as text. Case-insensitive. }
    function TrueTextOf(const PropertyName: string): string;
    function FalseTextOf(const PropertyName: string): string;
    { What follows is for the schema written from the classes (pasbernate.schema) and for nothing
      else: the library does not check a value before writing it, it is the database that refuses
      it, if its tables were made from that schema. }
    { How many characters a text holds: its column is a varchar(Characters). For a property whose
      column is a text (a string, an enumeration by name, a Boolean stored as two texts, a
      converter that gives a text). It is Hibernate's length="80". }
    procedure Length(const PropertyName: string; Characters: Int);
    { The column refuses NULL (not-null="true"). An empty text and a zero are not NULL, unless
      the mapping says EmptyIsNull: with both, the database refuses what is left empty. }
    procedure NotNull(const PropertyName: string);
    { The column refuses a value another row already has (unique="true"). NULL is not a value: with
      EmptyIsNull any number of rows can leave it empty. }
    procedure Unique(const PropertyName: string);
    { The column of a link has a foreign key to the table of the other class: the database refuses
      a link to a row that is not there, and refuses to delete a row that others point to.
      PropertyName is a link of the class, declared before or after this:
        Reference    the column is in the table of this class. A link that may be missing must be
                     EmptyIsNull: a zero would point to the row 0;
        Children     the column is in the table of the items, and it is the same foreign key their
                     Reference would declare: said on either side, or on both, it is written once;
        ManyToMany   the two columns of the table in the middle, each to its table.
      The two classes must be in the same database. }
    procedure ForeignKey(const PropertyName: string);
    { 0 if the property has no length. Case-insensitive, as the three below. }
    function LengthOf(const PropertyName: string): Int;
    { True if Length named the property, whatever number it gave. }
    function HasLength(const PropertyName: string): Boolean;
    function IsNotNull(const PropertyName: string): Boolean;
    function IsUnique(const PropertyName: string): Boolean;
    function HasForeignKey(const PropertyName: string): Boolean;
    { The properties named by ForeignKey, for whoever checks that they are links. }
    function ForeignKeyNames: TList<String>;
    { From here on only the key and the listed properties (Column, EmptyIsNull, BooleanAs, Length,
      NotNull, Unique) are columns: a property added to the class tomorrow does not become a
      column by itself. }
    procedure OnlyListed;
    function IsOnlyListed: Boolean;
    { True if the property is named by one of the methods listed at OnlyListed. }
    function IsListed(const PropertyName: string): Boolean;
    { A property that is not stored in the table. }
    procedure Skip(const PropertyName: string);
    { A property whose zero, or empty text, or false, is written as NULL in the table: in Pascal
      a property cannot be "null", and a NULL column is read as zero or empty; without this
      declaration reading a row and writing it back would change that NULL into 0 or ''. (Dates
      do not need it: a date never assigned is always sent as NULL.) }
    procedure EmptyIsNull(const PropertyName: string);
    { Many to one: the property PropertyName is an object of another class with a table, the one
      whose key is in the property By of this class (Category, for CategoryId). }
    procedure Reference(const PropertyName, By: string);
    { One to many: the property PropertyName is a list of objects of another class with a
      table, those that have the key of this one in their property By (Lines, for OrderId);
      OrderBy is the property of that class that orders them, if their key is not enough. }
    procedure Children(const PropertyName, By: string; const OrderBy: string = '');
    { Many to many: the property PropertyName is a list of objects of another class with a table;
      who goes with whom is in the rows of a table in the middle, Through, which has no class:
      OwnColumn holds the key of this class, OtherColumn the key of the other
      (ManyToMany('Tags', 'book_tags', 'book_id', 'tag_id')). The list is loaded with LoadChildren;
      for a managed object whose list is loaded, Flush adds and removes the rows in the middle
      as items enter and leave the list. The items themselves are never written. }
    procedure ManyToMany(const PropertyName, Through, OwnColumn, OtherColumn: string; const OrderBy: string = '');
    { What the session writes for the object it also writes for the linked objects of PropertyName,
      declared earlier with Reference or Children. Mode: 'save' (new linked objects are inserted,
      changed ones are written, the link receives the key) or 'all' (in addition, deleting the
      object deletes the rows of the list; only for Children). It is Hibernate's cascade. }
    procedure Cascade(const PropertyName, Mode: string);
    { An item removed from the list PropertyName (Children with Cascade) is a row to delete:
      Hibernate's delete-orphan. }
    procedure DeleteOrphans(const PropertyName: string);
    function Associations: TList<TOrmAssociation>;
    { A query of the class with a name (pasbernate.hql), in the manner of Hibernate's named
      queries: Dao.NamedQuery(Name) gives it ready for its parameters. It is read and checked with
      the mapping, so a text that does not hold stops the program where the mappings are
      checked, not the page that would use it. The last one said with a name is the one that counts. }
    procedure NamedQuery(const Name, Text: string);
    { The names, in lowercase, and the texts, in the same order. }
    function QueryNames: TList<String>;
    function QueryTexts: TList<String>;
    { What Other declares replaces what is declared here: table, database and key
      if it gives them, and property by property; the rest stays. }
    procedure ReplaceWith(Other: TOrmMapping);
    function TableName: string;
    function DatabaseName: string;
    function KeyName: string;
    { '' if the property follows the rule. Case-insensitive. }
    function ColumnOf(const PropertyName: string): string;
    function IsSkipped(const PropertyName: string): Boolean;
    function IsEmptyNull(const PropertyName: string): Boolean;
    { The properties named by Column, Skip, EmptyIsNull, Length…, for whoever checks that they exist. }
    function Named: TList<String>;
  end;

{ The mapping declared by the host for a class ('TCategory'), case-insensitive.
  OrmDeclareMapping creates it (or starts it over); OrmDeclaredMapping gives nil if there is none.
  Declare it at startup, before the mappings are used. }
function OrmDeclareMapping(const ClassName: string): TOrmMapping;
function OrmDeclaredMapping(const ClassName: string): TOrmMapping;
procedure OrmResetMappings;
{ A number that changes whenever the declared mappings do: whoever keeps something built from
  them (the plans) compares it. A mapping changed after it was used is not noticed: call
  OrmMappingsChanged. }
function OrmMappingGeneration: Int;
procedure OrmMappingsChanged;

{ PriceCents becomes price_cents, Id id, VATCode vat_code. }
function OrmColumnName(const PropertyName: string): string;
{ True if Name can go as it is into the text of an SQL statement: a letter or an underscore,
  then letters, digits and underscores; at most 63. Table and column names are not values and
  cannot be parameters: that is why only these are accepted. }
function OrmIsSqlName(const Name: string): Boolean;

implementation

var
  GDeclared: TOrderedDictionary<string, TOrmMapping>;
  GGeneration: Int;

function OrmMappingGeneration: Int;
begin
  Result := GGeneration;
end;

procedure OrmMappingsChanged;
begin
  GGeneration := GGeneration + 1;
end;

function OrmDeclareMapping(const ClassName: string): TOrmMapping;
begin
  if GDeclared = nil then
    GDeclared := TOrderedDictionary<string, TOrmMapping>.Create();
  Result := TOrmMapping.Create();
  GDeclared[LowerCase(ClassName)] := Result;
  OrmMappingsChanged();
end;

function OrmDeclaredMapping(const ClassName: string): TOrmMapping;
begin
  Result := nil;
  if GDeclared = nil then
    Exit;
  if not GDeclared.TryGetValue(LowerCase(ClassName), Result) then
    Result := nil;
end;

procedure OrmResetMappings;
begin
  GDeclared := nil;
  OrmMappingsChanged();
end;

function OrmColumnName(const PropertyName: string): string;
var
  Position, Code, Before, After: Int;
  Builder: TStringBuilder;
  IsUpper: Boolean;
begin
  Builder := TStringBuilder.Create();
  for Position := 0 to Length(PropertyName) - 1 do
  begin
    Code := PropertyName[Position];
    IsUpper := (Code >= 65) and (Code <= 90);
    if IsUpper and (Position > 0) then
    begin
      Before := PropertyName[Position - 1];
      After := 0;
      if Position + 1 < Length(PropertyName) then
        After := PropertyName[Position + 1];
      { a capital after a lowercase letter or a digit (priceCents), or the last one of an
        acronym followed by a lowercase letter (VATCode: vat_code) }
      if ((Before >= 97) and (Before <= 122)) or ((Before >= 48) and (Before <= 57))
        or ((Before >= 65) and (Before <= 90) and (After >= 97) and (After <= 122)) then
        Builder.Append('_');
    end;
    if IsUpper then
      Builder.AppendByte(Byte(Code + 32))
    else
      Builder.AppendByte(Byte(Code));
  end;
  Result := Builder.ToString();
end;

function OrmIsSqlName(const Name: string): Boolean;
var
  Position, Code: Int;
begin
  Result := (Name <> '') and (Length(Name) <= 63);
  for Position := 0 to Length(Name) - 1 do
  begin
    Code := Name[Position];
    if not (((Code >= 97) and (Code <= 122)) or ((Code >= 65) and (Code <= 90)) or (Code = 95)
      or ((Code >= 48) and (Code <= 57) and (Position > 0))) then
      Result := False;
  end;
end;

{ Where a property is in a list of names, -1 if it is not there. Case-insensitive. }
function NamePosition(Among: TList<String>; const PropertyName: string): Int;
var
  Index: Int;
begin
  Result := -1;
  for Index := 0 to Among.Count - 1 do
    if LowerCase(Among[Index]) = LowerCase(PropertyName) then
      Result := Index;
end;

constructor TOrmMapping.Create;
begin
  FLengthNames := TList<String>.Create();
  FLengths := TList<Int>.Create();
  FNotNull := TList<String>.Create();
  FUnique := TList<String>.Create();
  FForeignKeys := TList<String>.Create();
  FTable := '';
  FOnlyListed := False;
  FDatabase := '';
  FKey := '';
  FProperties := TList<String>.Create();
  FColumns := TList<String>.Create();
  FSkipped := TList<String>.Create();
  FEmptyIsNull := TList<String>.Create();
  FAssociations := TList<TOrmAssociation>.Create();
  FReadOnly := False;
  FWhere := '';
  FConverted := TList<String>.Create();
  FEnumForms := TList<String>.Create();
  FConverters := TList<TObject>.Create();
  FBooleans := TList<String>.Create();
  FTrueTexts := TList<String>.Create();
  FFormulaNames := TList<String>.Create();
  FFormulaTexts := TList<String>.Create();
  FFalseTexts := TList<String>.Create();
  FQueryNames := TList<String>.Create();
  FQueryTexts := TList<String>.Create();
end;

procedure TOrmMapping.NamedQuery(const Name, Text: string);
var
  Found: Int;
begin
  Found := FQueryNames.IndexOf(LowerCase(Name));
  if Found >= 0 then
    FQueryTexts[Found] := Text
  else
  begin
    FQueryNames.Add(LowerCase(Name));
    FQueryTexts.Add(Text);
  end;
end;

function TOrmMapping.QueryNames: TList<String>;
begin
  Result := FQueryNames;
end;

function TOrmMapping.QueryTexts: TList<String>;
begin
  Result := FQueryTexts;
end;

procedure TOrmMapping.Associate(const PropertyName, By, OrderBy: string; IsList: Boolean);
var
  Index: Int;
  Found: TOrmAssociation;
begin
  { the last thing said about a property is the one that counts }
  for Index := FAssociations.Count - 1 downto 0 do
    if LowerCase(FAssociations[Index].PropertyName) = LowerCase(PropertyName) then
      FAssociations.Delete(Index);
  Found := TOrmAssociation.Create();
  Found.PropertyName := PropertyName;
  Found.By := By;
  Found.OrderBy := OrderBy;
  Found.IsList := IsList;
  Found.Cascade := '';
  Found.Orphans := False;
  Found.Through := '';
  Found.OwnColumn := '';
  Found.OtherColumn := '';
  FAssociations.Add(Found);
end;

procedure TOrmMapping.Cascade(const PropertyName, Mode: string);
var
  Index: Int;
begin
  if (Mode <> 'save') and (Mode <> 'all') then
    raise OrmFault('bad-cascade', [Mode]);
  for Index := 0 to FAssociations.Count - 1 do
    if LowerCase(FAssociations[Index].PropertyName) = LowerCase(PropertyName) then
    begin
      FAssociations[Index].Cascade := Mode;
      Exit;
    end;
  raise OrmFault('cascade-undeclared', [PropertyName]);
end;

procedure TOrmMapping.DeleteOrphans(const PropertyName: string);
var
  Index: Int;
begin
  for Index := 0 to FAssociations.Count - 1 do
    if LowerCase(FAssociations[Index].PropertyName) = LowerCase(PropertyName) then
    begin
      FAssociations[Index].Orphans := True;
      Exit;
    end;
  raise OrmFault('orphans-undeclared', [PropertyName]);
end;

procedure TOrmMapping.Reference(const PropertyName, By: string);
begin
  Associate(PropertyName, By, '', False);
end;

procedure TOrmMapping.Children(const PropertyName, By: string; const OrderBy: string = '');
begin
  Associate(PropertyName, By, OrderBy, True);
end;

procedure TOrmMapping.ManyToMany(const PropertyName, Through, OwnColumn, OtherColumn: string; const OrderBy: string = '');
begin
  Associate(PropertyName, '', OrderBy, True);
  FAssociations[FAssociations.Count - 1].Through := Through;
  FAssociations[FAssociations.Count - 1].OwnColumn := OwnColumn;
  FAssociations[FAssociations.Count - 1].OtherColumn := OtherColumn;
end;

function TOrmMapping.Associations: TList<TOrmAssociation>;
begin
  Result := FAssociations;
end;

function TOrmMapping.IndexOfProperty(const Name: string): Int;
var
  Index: Int;
begin
  Result := -1;
  for Index := 0 to FProperties.Count - 1 do
    if LowerCase(FProperties[Index]) = LowerCase(Name) then
      Result := Index;
end;

procedure TOrmMapping.Table(const Name: string);
begin
  FTable := Name;
end;

procedure TOrmMapping.Database(const Name: string);
begin
  FDatabase := Name;
end;

procedure TOrmMapping.Key(const PropertyName: string);
begin
  FKey := PropertyName;
end;

procedure TOrmMapping.Length(const PropertyName: string; Characters: Int);
var
  Position: Int;
begin
  Position := NamePosition(FLengthNames, PropertyName);
  if Position >= 0 then
    FLengths[Position] := Characters
  else
  begin
    FLengthNames.Add(PropertyName);
    FLengths.Add(Characters);
  end;
end;

procedure TOrmMapping.NotNull(const PropertyName: string);
begin
  if not IsNotNull(PropertyName) then
    FNotNull.Add(PropertyName);
end;

procedure TOrmMapping.Unique(const PropertyName: string);
begin
  if not IsUnique(PropertyName) then
    FUnique.Add(PropertyName);
end;

procedure TOrmMapping.ForeignKey(const PropertyName: string);
begin
  if not HasForeignKey(PropertyName) then
    FForeignKeys.Add(PropertyName);
end;

function TOrmMapping.LengthOf(const PropertyName: string): Int;
begin
  Result := 0;
  if HasLength(PropertyName) then
    Result := FLengths[NamePosition(FLengthNames, PropertyName)];
end;

function TOrmMapping.HasLength(const PropertyName: string): Boolean;
begin
  Result := NamePosition(FLengthNames, PropertyName) >= 0;
end;

function TOrmMapping.IsNotNull(const PropertyName: string): Boolean;
begin
  Result := NamePosition(FNotNull, PropertyName) >= 0;
end;

function TOrmMapping.IsUnique(const PropertyName: string): Boolean;
begin
  Result := NamePosition(FUnique, PropertyName) >= 0;
end;

function TOrmMapping.HasForeignKey(const PropertyName: string): Boolean;
begin
  Result := NamePosition(FForeignKeys, PropertyName) >= 0;
end;

function TOrmMapping.ForeignKeyNames: TList<String>;
begin
  Result := FForeignKeys;
end;

procedure TOrmMapping.ReadOnly;
begin
  FReadOnly := True;
end;

function TOrmMapping.IsReadOnly: Boolean;
begin
  Result := FReadOnly;
end;

function TOrmMapping.IndexOfBoolean(const Name: string): Int;
var
  Index: Int;
begin
  Result := -1;
  for Index := 0 to FBooleans.Count - 1 do
    if LowerCase(FBooleans[Index]) = LowerCase(Name) then
      Result := Index;
end;

function TOrmMapping.IndexOfConverted(const Name: string): Int;
var
  Index: Int;
begin
  Result := -1;
  for Index := 0 to FConverted.Count - 1 do
    if LowerCase(FConverted[Index]) = LowerCase(Name) then
      Result := Index;
end;

procedure TOrmMapping.SetConverted(const PropertyName, Form: string; Converter: TObject);
var
  Index: Int;
begin
  Index := IndexOfConverted(PropertyName);
  if Index < 0 then
  begin
    FConverted.Add(PropertyName);
    FEnumForms.Add(Form);
    FConverters.Add(Converter);
  end
  else
  begin
    FEnumForms[Index] := Form;
    FConverters[Index] := Converter;
  end;
end;

procedure TOrmMapping.Convert(const PropertyName: string; Converter: TObject);
begin
  SetConverted(PropertyName, '', Converter);
end;

procedure TOrmMapping.EnumByName(const PropertyName: string);
begin
  SetConverted(PropertyName, 'name', nil);
end;

procedure TOrmMapping.EnumByNumber(const PropertyName: string);
begin
  SetConverted(PropertyName, 'number', nil);
end;

function TOrmMapping.ConverterOf(const PropertyName: string): TObject;
begin
  Result := nil;
  if IndexOfConverted(PropertyName) >= 0 then
    Result := FConverters[IndexOfConverted(PropertyName)];
end;

function TOrmMapping.EnumFormOf(const PropertyName: string): string;
begin
  Result := '';
  if IndexOfConverted(PropertyName) >= 0 then
    Result := FEnumForms[IndexOfConverted(PropertyName)];
end;

function TOrmMapping.ConvertedNames: TList<String>;
var
  Index: Int;
begin
  Result := TList<String>.Create();
  for Index := 0 to FConverted.Count - 1 do
    Result.Add(FConverted[Index]);
end;

procedure TOrmMapping.BooleanAs(const PropertyName, TrueText, FalseText: string);
var
  Index: Int;
begin
  Index := IndexOfBoolean(PropertyName);
  if Index < 0 then
  begin
    FBooleans.Add(PropertyName);
    FTrueTexts.Add(TrueText);
    FFalseTexts.Add(FalseText);
  end
  else
  begin
    FTrueTexts[Index] := TrueText;
    FFalseTexts[Index] := FalseText;
  end;
end;

procedure TOrmMapping.Where(const Sql: string);
begin
  FWhere := Sql;
end;

function TOrmMapping.WhereText: string;
begin
  Result := FWhere;
end;

procedure TOrmMapping.Formula(const PropertyName, Sql: string);
var
  Index: Int;
begin
  for Index := 0 to FFormulaNames.Count - 1 do
    if LowerCase(FFormulaNames[Index]) = LowerCase(PropertyName) then
    begin
      FFormulaTexts[Index] := Sql;
      Exit;
    end;
  FFormulaNames.Add(PropertyName);
  FFormulaTexts.Add(Sql);
end;

function TOrmMapping.FormulaOf(const PropertyName: string): string;
var
  Index: Int;
begin
  Result := '';
  for Index := 0 to FFormulaNames.Count - 1 do
    if LowerCase(FFormulaNames[Index]) = LowerCase(PropertyName) then
      Result := FFormulaTexts[Index];
end;

function TOrmMapping.FormulaNames: TList<String>;
begin
  Result := FFormulaNames;
end;

function TOrmMapping.TrueTextOf(const PropertyName: string): string;
begin
  Result := '';
  if IndexOfBoolean(PropertyName) >= 0 then
    Result := FTrueTexts[IndexOfBoolean(PropertyName)];
end;

function TOrmMapping.FalseTextOf(const PropertyName: string): string;
begin
  Result := '';
  if IndexOfBoolean(PropertyName) >= 0 then
    Result := FFalseTexts[IndexOfBoolean(PropertyName)];
end;

procedure TOrmMapping.Version(const PropertyName: string);
begin
  FVersion := PropertyName;
end;

function TOrmMapping.VersionName: string;
begin
  Result := FVersion;
end;

procedure TOrmMapping.Column(const PropertyName: string; const ColumnName: string);
var
  Index: Int;
begin
  Index := IndexOfProperty(PropertyName);
  if Index < 0 then
  begin
    FProperties.Add(PropertyName);
    FColumns.Add(ColumnName);
  end
  else if ColumnName <> '' then
    FColumns[Index] := ColumnName;
  { the last thing said about a property is the one that counts }
  for Index := FSkipped.Count - 1 downto 0 do
    if LowerCase(FSkipped[Index]) = LowerCase(PropertyName) then
      FSkipped.Delete(Index);
end;

procedure TOrmMapping.Skip(const PropertyName: string);
var
  Index: Int;
begin
  Index := IndexOfProperty(PropertyName);
  if Index >= 0 then
  begin
    FProperties.Delete(Index);
    FColumns.Delete(Index);
  end;
  if not IsSkipped(PropertyName) then
    FSkipped.Add(PropertyName);
end;

procedure TOrmMapping.EmptyIsNull(const PropertyName: string);
begin
  if not IsEmptyNull(PropertyName) then
    FEmptyIsNull.Add(PropertyName);
end;

function TOrmMapping.IsEmptyNull(const PropertyName: string): Boolean;
var
  Index: Int;
begin
  Result := False;
  for Index := 0 to FEmptyIsNull.Count - 1 do
    if LowerCase(FEmptyIsNull[Index]) = LowerCase(PropertyName) then
      Result := True;
end;

procedure TOrmMapping.ReplaceWith(Other: TOrmMapping);
var
  Index: Int;
begin
  if Other = nil then
    Exit;
  if Other.FTable <> '' then
    FTable := Other.FTable;
  if Other.FDatabase <> '' then
    FDatabase := Other.FDatabase;
  if Other.FKey <> '' then
    FKey := Other.FKey;
  if Other.FVersion <> '' then
    FVersion := Other.FVersion;
  if Other.FOnlyListed then
    FOnlyListed := True;
  if Other.FReadOnly then
    FReadOnly := True;
  if Other.FWhere <> '' then
    FWhere := Other.FWhere;
  for Index := 0 to Other.FBooleans.Count - 1 do
    BooleanAs(Other.FBooleans[Index], Other.FTrueTexts[Index], Other.FFalseTexts[Index]);
  for Index := 0 to Other.FConverted.Count - 1 do
    SetConverted(Other.FConverted[Index], Other.FEnumForms[Index], Other.FConverters[Index]);
  for Index := 0 to Other.FFormulaNames.Count - 1 do
    Formula(Other.FFormulaNames[Index], Other.FFormulaTexts[Index]);
  for Index := 0 to Other.FProperties.Count - 1 do
    Column(Other.FProperties[Index], Other.FColumns[Index]);
  for Index := 0 to Other.FSkipped.Count - 1 do
    Skip(Other.FSkipped[Index]);
  for Index := 0 to Other.FEmptyIsNull.Count - 1 do
    EmptyIsNull(Other.FEmptyIsNull[Index]);
  for Index := 0 to Other.FLengthNames.Count - 1 do
    Length(Other.FLengthNames[Index], Other.FLengths[Index]);
  for Index := 0 to Other.FNotNull.Count - 1 do
    NotNull(Other.FNotNull[Index]);
  for Index := 0 to Other.FUnique.Count - 1 do
    Unique(Other.FUnique[Index]);
  for Index := 0 to Other.FAssociations.Count - 1 do
  begin
    { a link declared again starts over: its foreign key goes, as its cascade does }
    if HasForeignKey(Other.FAssociations[Index].PropertyName) then
      FForeignKeys.Delete(NamePosition(FForeignKeys, Other.FAssociations[Index].PropertyName));
    Associate(Other.FAssociations[Index].PropertyName, Other.FAssociations[Index].By, Other.FAssociations[Index].OrderBy,
      Other.FAssociations[Index].IsList);
    FAssociations[FAssociations.Count - 1].Cascade := Other.FAssociations[Index].Cascade;
    FAssociations[FAssociations.Count - 1].Orphans := Other.FAssociations[Index].Orphans;
    FAssociations[FAssociations.Count - 1].Through := Other.FAssociations[Index].Through;
    FAssociations[FAssociations.Count - 1].OwnColumn := Other.FAssociations[Index].OwnColumn;
    FAssociations[FAssociations.Count - 1].OtherColumn := Other.FAssociations[Index].OtherColumn;
  end;
  for Index := 0 to Other.FForeignKeys.Count - 1 do
    ForeignKey(Other.FForeignKeys[Index]);
  for Index := 0 to Other.FQueryNames.Count - 1 do
    NamedQuery(Other.FQueryNames[Index], Other.FQueryTexts[Index]);
end;

function TOrmMapping.TableName: string;
begin
  Result := FTable;
end;

function TOrmMapping.DatabaseName: string;
begin
  Result := FDatabase;
end;

function TOrmMapping.KeyName: string;
begin
  if FKey = '' then
    Result := 'Id'
  else
    Result := FKey;
end;

function TOrmMapping.ColumnOf(const PropertyName: string): string;
var
  Index: Int;
begin
  Index := IndexOfProperty(PropertyName);
  if Index < 0 then
    Result := ''
  else
    Result := FColumns[Index];
end;

function TOrmMapping.IsSkipped(const PropertyName: string): Boolean;
var
  Index: Int;
begin
  Result := False;
  for Index := 0 to FSkipped.Count - 1 do
    if LowerCase(FSkipped[Index]) = LowerCase(PropertyName) then
      Result := True;
end;

procedure TOrmMapping.OnlyListed;
begin
  FOnlyListed := True;
end;

function TOrmMapping.IsOnlyListed: Boolean;
begin
  Result := FOnlyListed;
end;

function TOrmMapping.IsListed(const PropertyName: string): Boolean;
var
  Index: Int;
begin
  Result := (IndexOfProperty(PropertyName) >= 0) or (IndexOfBoolean(PropertyName) >= 0) or HasLength(PropertyName)
    or IsNotNull(PropertyName) or IsUnique(PropertyName) or ((FVersion <> '') and (LowerCase(FVersion) = LowerCase(PropertyName)));
  for Index := 0 to FEmptyIsNull.Count - 1 do
    if LowerCase(FEmptyIsNull[Index]) = LowerCase(PropertyName) then
      Result := True;
end;

function TOrmMapping.Named: TList<String>;
var
  Index: Int;
begin
  Result := TList<String>.Create();
  for Index := 0 to FProperties.Count - 1 do
    Result.Add(FProperties[Index]);
  for Index := 0 to FSkipped.Count - 1 do
    Result.Add(FSkipped[Index]);
  for Index := 0 to FEmptyIsNull.Count - 1 do
    Result.Add(FEmptyIsNull[Index]);
  for Index := 0 to FBooleans.Count - 1 do
    Result.Add(FBooleans[Index]);
  for Index := 0 to FConverted.Count - 1 do
    Result.Add(FConverted[Index]);
  for Index := 0 to FLengthNames.Count - 1 do
    Result.Add(FLengthNames[Index]);
  for Index := 0 to FNotNull.Count - 1 do
    Result.Add(FNotNull[Index]);
  for Index := 0 to FUnique.Count - 1 do
    Result.Add(FUnique[Index]);
  if FVersion <> '' then
    Result.Add(FVersion);
end;

end.
