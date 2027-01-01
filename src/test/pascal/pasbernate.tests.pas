{ The library on a real SQLite database in a temporary folder, with two classes described by hand
  (authors and their books). With PASBERNATE_TEST_PG, PASBERNATE_TEST_MYSQL (MariaDB) and
  PASBERNATE_TEST_MYSQL8 (MySQL), addresses like postgres://user:password@host:port/database, the
  same scenarios against real servers: the database is dirtied with the tables pb_authors and
  pb_books. Without the variables those tests check nothing. }
unit pasbernate.tests;

interface

uses
  blaise.testing, SysUtils, StrUtils, Generics.Collections, DateUtils, IO.Files, basedb.target, basedb.connection,
  pasbernate.faults, pasbernate.mapping, pasbernate.meta, pasbernate.core, pasbernate.basedb, pasbernate.schema;

type
  TBook = class;

  TAuthor = class
  public
    Id: Int64;
    Name, Note: string;
    Born: TDate;
    Active: Boolean;
    Rating: Float64;
    Books: TList<TBook>;
    { many to many, through pb_favourites: books of any author }
    Favourites: TList<TBook>;
    constructor Create;
  end;

  TBook = class
  public
    Id, AuthorId, Pages: Int64;
    Title: string;
    { computed by the database when GFormula says how; not a column otherwise }
    Weight: Int64;
    Author: TAuthor;
  end;

  { The long books: another class on the table of the books, which sees only some of its rows. }
  TLongBook = class(TBook)
  end;

  { What the generator will write: here by hand. }
  TAuthorClass = class(TOrmClass)
  public
    constructor Create;
    function TypeName: string; override;
    function NewObject: TObject; override;
    procedure Declare(Entity: TObject; Into: TOrmMapping); override;
    function Load(Entity: TObject; Found: TOrmProperty): TOrmValue; override;
    procedure Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue); override;
    function Child(Entity: TObject; const Name: string): TObject; override;
    procedure SetChild(Entity: TObject; const Name: string; Value: TObject); override;
    function ItemCount(Entity: TObject; const Name: string): Int; override;
    function Item(Entity: TObject; const Name: string; Index: Int): TObject; override;
    procedure AddItem(Entity: TObject; const Name: string; Value: TObject); override;
  end;

  TBookClass = class(TOrmClass)
  public
    constructor Create;
    function TypeName: string; override;
    function NewObject: TObject; override;
    procedure Declare(Entity: TObject; Into: TOrmMapping); override;
    function Load(Entity: TObject; Found: TOrmProperty): TOrmValue; override;
    procedure Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue); override;
    function Child(Entity: TObject; const Name: string): TObject; override;
    procedure SetChild(Entity: TObject; const Name: string; Value: TObject); override;
    function ItemCount(Entity: TObject; const Name: string): Int; override;
    function Item(Entity: TObject; const Name: string; Index: Int): TObject; override;
    procedure AddItem(Entity: TObject; const Name: string; Value: TObject); override;
  end;

  TLongBookClass = class(TBookClass)
  public
    function TypeName: string; override;
    function NewObject: TObject; override;
    procedure Declare(Entity: TObject; Into: TOrmMapping); override;
  end;

  { A class whose key is a text the program gives: the code of a country. }
  TCity = class;

  TCountry = class
  public
    Code, Name, Zone: string;
    { its cities: the rows of pb_cities that carry its code }
    Cities: TList<TCity>;
    { many to many, through pb_twins: cities of any country }
    Twins: TList<TCity>;
    constructor Create;
  end;

  { A class with a number key that links to one with a text key. }
  TCity = class
  public
    Id: Int64;
    Name, CountryCode: string;
    Country: TCountry;
  end;

  TCityClass = class(TOrmClass)
  public
    constructor Create;
    function TypeName: string; override;
    function NewObject: TObject; override;
    procedure Declare(Entity: TObject; Into: TOrmMapping); override;
    function Load(Entity: TObject; Found: TOrmProperty): TOrmValue; override;
    procedure Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue); override;
    function Child(Entity: TObject; const Name: string): TObject; override;
    procedure SetChild(Entity: TObject; const Name: string; Value: TObject); override;
    function ItemCount(Entity: TObject; const Name: string): Int; override;
    function Item(Entity: TObject; const Name: string; Index: Int): TObject; override;
    procedure AddItem(Entity: TObject; const Name: string; Value: TObject); override;
  end;

  TCountryClass = class(TOrmClass)
  public
    constructor Create;
    function TypeName: string; override;
    function NewObject: TObject; override;
    procedure Declare(Entity: TObject; Into: TOrmMapping); override;
    function Load(Entity: TObject; Found: TOrmProperty): TOrmValue; override;
    procedure Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue); override;
    function Child(Entity: TObject; const Name: string): TObject; override;
    procedure SetChild(Entity: TObject; const Name: string; Value: TObject); override;
    function ItemCount(Entity: TObject; const Name: string): Int; override;
    function Item(Entity: TObject; const Name: string; Index: Int): TObject; override;
    procedure AddItem(Entity: TObject; const Name: string; Value: TObject); override;
  end;

  TTestRegistry = class(TOrmRegistry)
  public
    Authors: TAuthorClass;
    Books: TBookClass;
    LongBooks: TLongBookClass;
    Countries: TCountryClass;
    Cities: TCityClass;
    function Find(const TypeName: string): TOrmClass; override;
  end;

  TAuthorDao = class(TOrmDao)
  protected
    function NewEntity: TObject; override;
    procedure DefaultOrder(Into: TOrmExample); override;
  end;

  TBookDao = class(TOrmDao)
  protected
    function NewEntity: TObject; override;
  end;

  { Books in the order of their authors, when the caller asks for no order; Keep: with those that have none. }
  TBooksByAuthorDao = class(TBookDao)
  protected
    procedure DefaultOrder(Into: TOrmExample); override;
  public
    Keep: Boolean;
  end;

  TCountryDao = class(TOrmDao)
  protected
    function NewEntity: TObject; override;
  end;

  TCityDao = class(TOrmDao)
  protected
    function NewEntity: TObject; override;
  end;

  TItalianTexts = class(TOrmTexts)
  public
    function Compose(const Fault: string; Parts: TList<String>): string; override;
  end;

  TPasbernateTests = class(TTestCase)
  private
    FFolder: string;
    FConnection: TDbConnection;
    FOpened: string;
    FOnMysql: Boolean;
    FDatabase: TOrmBasedb;
    FAuthors: TAuthorDao;
    FBooks: TBookDao;
    FCountries: TCountryDao;
    FCities: TCityDao;
    FWorkAuthor: TAuthor;
    FWorkBook: TBook;
    { what the last query functions tried did not give as expected: all of them, for one message }
    FWrong: string;
    procedure Open(const Address: string);
    procedure NewUnitOfWork;
    function Number(const Sql: string): Int64;
    procedure Run(const Sql: string);
    function Author(const Name: string; Year: Int; Rating: Float64): TAuthor;
    function Book(const Title: string; AuthorId, Pages: Int64): TBook;
    function Names(Found: TList<TObject>): string;
    function FaultOf(const BadKey: string): string;
    procedure SeedAuthors;
    function Country(const Code, Name, Zone: string): TCountry;
    function KeyFault(Dao: TOrmDao; const What: string): string;
    procedure TextKeys;
    function City(const Name, CountryCode: string): TCity;
    function CityNames(Cities: TList<TCity>): string;
    function LinkFault(const By: string): string;
    function ConverterFault(const What: string): string;
    procedure TextKeyLinks;
    procedure Crud;
    procedure ByExample;
    procedure Links;
    procedure AcrossLinks;
    function BookFault(Example: TOrmExample): string;
    function Shown(Example: TOrmExample): string;
    procedure Session;
    procedure Cascade;
    procedure Versions;
    procedure ReadOnlyAndTexts;
    procedure ManyToMany;
    procedure NeedLoadsTogether;
    procedure QueryLanguage;
    function Shelf(Query: TOrmHql): string;
    function Writers(Query: TOrmHql): string;
    function QueryFault(const Text: string): string;
    function FaultCode(Dao: TOrmDao; const Text: string): string;
    function Ints(const Values: array of Int): TList<Int>;
    function Texts(const Values: array of string): TList<String>;
    function RunFault(Query: TOrmHql): string;
    procedure QueryLists;
    procedure QuerySyntax;
    procedure QueryBooleans;
    procedure QueryJoins;
    { the rows of a query, whatever is in them: an object by its name, nil if there is none }
    function Mixed(Query: TOrmHql): string;
    procedure QueryObjects;
    procedure QueryClasses;
    procedure QueryRightJoins;
    procedure Says(const Expected, Expression: string);
    procedure SaysOf(const Expected: string; Query: TOrmHql);
    procedure QuerySameValues;
    procedure QueryCase;
    procedure QueryFunctions;
    procedure QueryDates;
    function BooksNow: string;
    function Changed(const Text: string): Int;
    function ExecuteFault(Query: TOrmHql): string;
    procedure SeedBooks;
    procedure BulkUpdate;
    procedure BulkDelete;
    procedure BulkRules;
    procedure BulkSession;
    procedure BulkFaults;
    procedure JoinedLists;
    procedure QuerySets;
    procedure QuerySetObjects;
    procedure QueryInside;
    procedure QueryTuples;
    procedure QueryThrough;
    procedure ImplicitJoins;
    { the books an example gives, by every road: all, counted, in pages }
    function Agreed(Example: TOrmExample): string;
    function Grouped(Example: TOrmExample; const PropertyName: string): string;
    procedure CriteriaJoins;
    procedure QueryTogether;
    procedure Tries(const Expected, Text: string);
    procedure BulkWork;
    procedure BulkFailingWork;
    procedure Subqueries;
    procedure Measure;
    procedure Timed(const Title: string; OfBooks: Boolean; const Text: string; Pages: Int64; Rounds, Mode: Int);
    procedure QueryValues;
    procedure TheSession;
    procedure SchemaFromTheClasses;
    procedure Formulas;
    procedure FixedFilter;
    function FilterFault(const Text: string): string;
    function Table(Query: TOrmHql): string;
    function Titles(Books: TList<TBook>): string;
    function Refused(const What: string; Given: TBook): string;
    function StaleOf(Books: TOrmDao; Given: TBook; Managed: Boolean): string;
    procedure OnServer(const Address: string);
    procedure RenameWork;
    procedure FailingWork;
    procedure CascadeWork;
    procedure OrphanWork;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure PlanFromTheMapping;
    procedure FaultsCarryCodeAndParts;
    procedure CrudOnSqlite;
    procedure ByExampleOnSqlite;
    procedure LinksOnSqlite;
    procedure AcrossLinksOnSqlite;
    procedure SessionOnSqlite;
    procedure CascadeOnSqlite;
    procedure VersionsOnSqlite;
    procedure ReadOnlyAndTextsOnSqlite;
    procedure ManyToManyOnSqlite;
    procedure NeedOnSqlite;
    procedure QueryLanguageOnSqlite;
    procedure QueryListsOnSqlite;
    procedure QuerySyntaxOnSqlite;
    procedure QueryBooleansOnSqlite;
    procedure QueryJoinsOnSqlite;
    procedure QueryObjectsOnSqlite;
    procedure QueryClassesOnSqlite;
    procedure QueryRightJoinsOnSqlite;
    procedure QuerySameValuesOnSqlite;
    procedure QueryCaseOnSqlite;
    procedure QueryFunctionsOnSqlite;
    procedure QueryDatesOnSqlite;
    procedure BulkUpdateOnSqlite;
    procedure BulkDeleteOnSqlite;
    procedure BulkRulesOnSqlite;
    procedure BulkSessionOnSqlite;
    procedure BulkFaultsOnSqlite;
    procedure JoinedListsOnSqlite;
    procedure SubqueriesOnSqlite;
    procedure QuerySetsOnSqlite;
    procedure QuerySetObjectsOnSqlite;
    procedure QueryInsideOnSqlite;
    procedure QueryTuplesOnSqlite;
    procedure QueryThroughOnSqlite;
    procedure ImplicitJoinsOnSqlite;
    procedure CriteriaJoinsOnSqlite;
    procedure QueryTogetherOnSqlite;
    procedure QueryValuesOnSqlite;
    procedure TheSessionOnSqlite;
    procedure SchemaFromTheClassesOnSqlite;
    procedure FormulasOnSqlite;
    procedure FixedFilterOnSqlite;
    procedure TextKeysOnSqlite;
    procedure TextKeyLinksOnSqlite;
    procedure ConvertersThatDoNotStand;
    procedure OnPostgres;
    procedure OnMariaDb;
    procedure OnMysql;
  end;

implementation

var
  GRegistry: TTestRegistry;
  { how the list of books of an author is declared: the tests change it }
  GCascade: string;
  GOrphans: Boolean;
  GKeyName: string;
  { the property of a book that is its version ('Pages' in the tests of the versions) }
  GVersion: string;
  { a book is only read }
  GReadOnly: Boolean;
  { one more query with a name for the books, called "broken" ('' = none) }
  GBrokenQuery: string;
  { the two texts the "active" of an author is stored as, in the column of the note ('' = as a number) }
  GTrueText, GFalseText: string;
  { the table in the middle of the favourite books of an author, and whether its list asks for a cascade }
  GThrough: string;
  GThroughCascade: Boolean;
  { how the weight of a book is computed ('' = the property is not stored at all) }
  GFormula: string;
  { the fixed filter of the books ('' = none) }
  GWhere: string;
  { how the list of cities of a country is declared ('' = no cascade), and the property a city links by }
  GCityCascade: string;
  GCityBy: string;
  { the database of the cities }
  GCityDatabase: string;
  { the country of a city is written with the city }
  GCountryCascade: Boolean;
  { what the mapping of a country says wrongly about converters ('' = nothing) }
  GWrongConverter: string;

constructor TAuthor.Create;
begin
  Books := TList<TBook>.Create();
  Favourites := TList<TBook>.Create();
end;

{ ---------- TAuthorClass ---------- }

constructor TAuthorClass.Create;
begin
  inherited Create();
  AddProperty('Id', okInteger, True, False);
  AddProperty('Name', okText, True, False);
  AddProperty('Note', okText, True, False);
  AddProperty('Born', okDate, True, False);
  AddProperty('Active', okBoolean, True, False);
  AddProperty('Rating', okFloat, True, False);
  AddNested('Books', 'TBook', True, True, False);
  AddNested('Favourites', 'TBook', True, True, False);
end;

function TAuthorClass.TypeName: string;
begin
  Result := 'TAuthor';
end;

function TAuthorClass.NewObject: TObject;
begin
  Result := TAuthor.Create();
end;

procedure TAuthorClass.Declare(Entity: TObject; Into: TOrmMapping);
begin
  Into.Table('pb_authors');
  Into.Database('main');
  if GKeyName <> '' then
    Into.Key(GKeyName);
  if GTrueText <> '' then
  begin
    { the only free text column of the table plays the part: the note is not stored }
    Into.Skip('Note');
    Into.Column('Active', 'note');
    Into.BooleanAs('Active', GTrueText, GFalseText);
  end
  else
    Into.EmptyIsNull('Note');
  Into.Children('Books', 'AuthorId', 'Title');
  Into.ManyToMany('Favourites', GThrough, 'author_id', 'book_id', 'Title');
  if GThroughCascade then
    Into.Cascade('Favourites', 'save');
  if GCascade <> '' then
    Into.Cascade('Books', GCascade);
  if GOrphans then
    Into.DeleteOrphans('Books');
end;

function TAuthorClass.Load(Entity: TObject; Found: TOrmProperty): TOrmValue;
var
  Given: TAuthor;
begin
  Given := TAuthor(Entity);
  if Found.LowerName = 'id' then
    Result := OrmInteger(Given.Id)
  else if Found.LowerName = 'name' then
    Result := OrmText(Given.Name)
  else if Found.LowerName = 'note' then
    Result := OrmText(Given.Note)
  else if Found.LowerName = 'born' then
    Result := OrmDate(Given.Born)
  else if Found.LowerName = 'active' then
    Result := OrmBoolean(Given.Active)
  else
    Result := OrmFloat(Given.Rating);
end;

procedure TAuthorClass.Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue);
var
  Given: TAuthor;
begin
  Given := TAuthor(Entity);
  if Found.LowerName = 'id' then
    Given.Id := Value.IntValue
  else if Found.LowerName = 'name' then
    Given.Name := Value.Text
  else if Found.LowerName = 'note' then
    Given.Note := Value.Text
  else if Found.LowerName = 'born' then
    Given.Born := Value.Date
  else if Found.LowerName = 'active' then
    Given.Active := Value.IntValue <> 0
  else
    Given.Rating := Value.FloatValue;
end;

function TAuthorClass.Child(Entity: TObject; const Name: string): TObject;
begin
  Result := nil;
end;

procedure TAuthorClass.SetChild(Entity: TObject; const Name: string; Value: TObject);
begin
end;

function TAuthorClass.ItemCount(Entity: TObject; const Name: string): Int;
begin
  if Name = 'favourites' then
    Result := TAuthor(Entity).Favourites.Count
  else
    Result := TAuthor(Entity).Books.Count;
end;

function TAuthorClass.Item(Entity: TObject; const Name: string; Index: Int): TObject;
begin
  if Name = 'favourites' then
    Result := TAuthor(Entity).Favourites[Index]
  else
    Result := TAuthor(Entity).Books[Index];
end;

procedure TAuthorClass.AddItem(Entity: TObject; const Name: string; Value: TObject);
begin
  if Name = 'favourites' then
    TAuthor(Entity).Favourites.Add(TBook(Value))
  else
    TAuthor(Entity).Books.Add(TBook(Value));
end;

{ ---------- TBookClass ---------- }

constructor TBookClass.Create;
begin
  inherited Create();
  AddProperty('Id', okInteger, True, False);
  AddProperty('Title', okText, True, False);
  AddProperty('AuthorId', okInteger, True, False);
  AddProperty('Pages', okInteger, True, False);
  AddProperty('Weight', okInteger, True, False);
  AddNested('Author', 'TAuthor', False, True, False);
end;

function TBookClass.TypeName: string;
begin
  Result := 'TBook';
end;

function TBookClass.NewObject: TObject;
begin
  Result := TBook.Create();
end;

procedure TBookClass.Declare(Entity: TObject; Into: TOrmMapping);
begin
  Into.Table('pb_books');
  Into.Database('main');
  Into.Reference('Author', 'AuthorId');
  if GFormula <> '' then
    Into.Formula('Weight', GFormula)
  else
    Into.Skip('Weight');
  if GWhere <> '' then
    Into.Where(GWhere);
  if GVersion <> '' then
    Into.Version(GVersion);
  if GReadOnly then
    Into.ReadOnly();
  Into.NamedQuery('LongerThan', 'from TBook b where b.Pages > :pages order by b.Pages');
  Into.NamedQuery('pagesByAuthor', 'select b.Author.Name, sum(b.Pages) from TBook b where b.AuthorId > 0 group by b.Author.Name order by b.Author.Name');
  if GBrokenQuery <> '' then
    Into.NamedQuery('broken', GBrokenQuery);
end;

function TBookClass.Load(Entity: TObject; Found: TOrmProperty): TOrmValue;
var
  Given: TBook;
begin
  Given := TBook(Entity);
  if Found.LowerName = 'id' then
    Result := OrmInteger(Given.Id)
  else if Found.LowerName = 'title' then
    Result := OrmText(Given.Title)
  else if Found.LowerName = 'authorid' then
    Result := OrmInteger(Given.AuthorId)
  else if Found.LowerName = 'weight' then
    Result := OrmInteger(Given.Weight)
  else
    Result := OrmInteger(Given.Pages);
end;

procedure TBookClass.Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue);
var
  Given: TBook;
begin
  Given := TBook(Entity);
  if Found.LowerName = 'id' then
    Given.Id := Value.IntValue
  else if Found.LowerName = 'title' then
    Given.Title := Value.Text
  else if Found.LowerName = 'authorid' then
    Given.AuthorId := Value.IntValue
  else if Found.LowerName = 'weight' then
    Given.Weight := Value.IntValue
  else
    Given.Pages := Value.IntValue;
end;

function TBookClass.Child(Entity: TObject; const Name: string): TObject;
begin
  Result := TBook(Entity).Author;
end;

procedure TBookClass.SetChild(Entity: TObject; const Name: string; Value: TObject);
begin
  TBook(Entity).Author := TAuthor(Value);
end;

function TBookClass.ItemCount(Entity: TObject; const Name: string): Int;
begin
  Result := 0;
end;

function TBookClass.Item(Entity: TObject; const Name: string; Index: Int): TObject;
begin
  Result := nil;
end;

procedure TBookClass.AddItem(Entity: TObject; const Name: string; Value: TObject);
begin
end;

{ ---------- TCountryClass ---------- }

function TLongBookClass.TypeName: string;
begin
  Result := 'TLongBook';
end;

function TLongBookClass.NewObject: TObject;
begin
  Result := TLongBook.Create();
end;

procedure TLongBookClass.Declare(Entity: TObject; Into: TOrmMapping);
begin
  Into.Table('pb_books');
  Into.Database('main');
  Into.Reference('Author', 'AuthorId');
  Into.Skip('Weight');
  Into.Where('Pages >= 20');
end;

constructor TCountryClass.Create;
begin
  inherited Create();
  AddProperty('Code', okText, True, False);
  AddProperty('Name', okText, True, False);
  AddProperty('Zone', okText, True, False);
  AddNested('Cities', 'TCity', True, True, False);
  AddNested('Twins', 'TCity', True, True, False);
end;

constructor TCountry.Create;
begin
  Cities := TList<TCity>.Create();
  Twins := TList<TCity>.Create();
end;

function TCountryClass.TypeName: string;
begin
  Result := 'TCountry';
end;

function TCountryClass.NewObject: TObject;
begin
  Result := TCountry.Create();
end;

procedure TCountryClass.Declare(Entity: TObject; Into: TOrmMapping);
begin
  Into.Table('pb_countries');
  Into.Database('main');
  Into.Key('Code');
  Into.Children('Cities', 'CountryCode', 'Name');
  if GCityCascade <> '' then
  begin
    Into.Cascade('Cities', GCityCascade);
    Into.DeleteOrphans('Cities');
  end;
  Into.ManyToMany('Twins', 'pb_twins', 'country_code', 'city_id', 'Name');
  if GWrongConverter = 'enum' then
    Into.EnumByNumber('Name')
  else if GWrongConverter = 'object' then
    Into.Convert('Name', TCountry.Create())
  else if GWrongConverter = 'missing' then
    Into.EnumByName('Flag');
end;

function TCountryClass.Load(Entity: TObject; Found: TOrmProperty): TOrmValue;
begin
  if Found.LowerName = 'code' then
    Result := OrmText(TCountry(Entity).Code)
  else if Found.LowerName = 'name' then
    Result := OrmText(TCountry(Entity).Name)
  else
    Result := OrmText(TCountry(Entity).Zone);
end;

procedure TCountryClass.Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue);
begin
  if Found.LowerName = 'code' then
    TCountry(Entity).Code := Value.Text
  else if Found.LowerName = 'name' then
    TCountry(Entity).Name := Value.Text
  else
    TCountry(Entity).Zone := Value.Text;
end;

function TCountryClass.Child(Entity: TObject; const Name: string): TObject;
begin
  Result := nil;
end;

procedure TCountryClass.SetChild(Entity: TObject; const Name: string; Value: TObject);
begin
end;

function TCountryClass.ItemCount(Entity: TObject; const Name: string): Int;
begin
  if Name = 'twins' then
    Result := TCountry(Entity).Twins.Count
  else
    Result := TCountry(Entity).Cities.Count;
end;

function TCountryClass.Item(Entity: TObject; const Name: string; Index: Int): TObject;
begin
  if Name = 'twins' then
    Result := TCountry(Entity).Twins[Index]
  else
    Result := TCountry(Entity).Cities[Index];
end;

procedure TCountryClass.AddItem(Entity: TObject; const Name: string; Value: TObject);
begin
  if Name = 'twins' then
    TCountry(Entity).Twins.Add(TCity(Value))
  else
    TCountry(Entity).Cities.Add(TCity(Value));
end;

{ ---------- TCityClass ---------- }

constructor TCityClass.Create;
begin
  inherited Create();
  AddProperty('Id', okInteger, True, False);
  AddProperty('Name', okText, True, False);
  AddProperty('CountryCode', okText, True, False);
  AddNested('Country', 'TCountry', False, True, False);
end;

function TCityClass.TypeName: string;
begin
  Result := 'TCity';
end;

function TCityClass.NewObject: TObject;
begin
  Result := TCity.Create();
end;

procedure TCityClass.Declare(Entity: TObject; Into: TOrmMapping);
begin
  Into.Table('pb_cities');
  Into.Database(GCityDatabase);
  Into.EmptyIsNull('CountryCode');
  Into.Reference('Country', GCityBy);
  if GCountryCascade then
    Into.Cascade('Country', 'save');
end;

function TCityClass.Load(Entity: TObject; Found: TOrmProperty): TOrmValue;
begin
  if Found.LowerName = 'id' then
    Result := OrmInteger(TCity(Entity).Id)
  else if Found.LowerName = 'name' then
    Result := OrmText(TCity(Entity).Name)
  else
    Result := OrmText(TCity(Entity).CountryCode);
end;

procedure TCityClass.Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue);
begin
  if Found.LowerName = 'id' then
    TCity(Entity).Id := Value.IntValue
  else if Found.LowerName = 'name' then
    TCity(Entity).Name := Value.Text
  else
    TCity(Entity).CountryCode := Value.Text;
end;

function TCityClass.Child(Entity: TObject; const Name: string): TObject;
begin
  Result := TCity(Entity).Country;
end;

procedure TCityClass.SetChild(Entity: TObject; const Name: string; Value: TObject);
begin
  TCity(Entity).Country := TCountry(Value);
end;

function TCityClass.ItemCount(Entity: TObject; const Name: string): Int;
begin
  Result := 0;
end;

function TCityClass.Item(Entity: TObject; const Name: string; Index: Int): TObject;
begin
  Result := nil;
end;

procedure TCityClass.AddItem(Entity: TObject; const Name: string; Value: TObject);
begin
end;

function TCityDao.NewEntity: TObject;
begin
  Result := TCity.Create();
end;

function TCountryDao.NewEntity: TObject;
begin
  Result := TCountry.Create();
end;

function TTestRegistry.Find(const TypeName: string): TOrmClass;
begin
  Result := nil;
  if LowerCase(TypeName) = 'tcountry' then
    Result := Countries
  else if LowerCase(TypeName) = 'tcity' then
    Result := Cities
  else if LowerCase(TypeName) = 'tauthor' then
    Result := Authors
  else if LowerCase(TypeName) = 'tbook' then
    Result := Books
  else if LowerCase(TypeName) = 'tlongbook' then
    Result := LongBooks
  else
    { the classes described by the generator (shelfdescriptors) }
    Result := OrmClasses().Find(TypeName);
end;

function TAuthorDao.NewEntity: TObject;
begin
  Result := TAuthor.Create();
end;

procedure TAuthorDao.DefaultOrder(Into: TOrmExample);
begin
  Into.OrderBy('Name');
end;

function TBookDao.NewEntity: TObject;
begin
  Result := TBook.Create();
end;

function TItalianTexts.Compose(const Fault: string; Parts: TList<String>): string;
begin
  Result := '';
  if Fault = 'no-row' then
    Result := OrmFill('%1: nessuna riga con %2 = %3', Parts);
end;

{ ---------- the tests ---------- }

procedure TPasbernateTests.SetUp;
begin
  FFolder := ExcludeTrailingPathDelimiter(GetTempDir()) + '/pasbernate-' + IntToStr(GetProcessID());
  ForceDirectories(FFolder);
  GCascade := '';
  OrmMappingsChanged();
  GOrphans := False;
  OrmMappingsChanged();
  GKeyName := '';
  OrmMappingsChanged();
  GVersion := '';
  OrmMappingsChanged();
  GReadOnly := False;
  OrmMappingsChanged();
  GTrueText := '';
  OrmMappingsChanged();
  GFalseText := '';
  OrmMappingsChanged();
  GThrough := 'pb_favourites';
  OrmMappingsChanged();
  GThroughCascade := False;
  OrmMappingsChanged();
  GCityCascade := '';
  GCityBy := 'CountryCode';
  GCityDatabase := 'main';
  GCountryCascade := False;
  GWrongConverter := '';
  OrmMappingsChanged();
  FConnection := nil;
  OrmUseTexts(nil);
end;

procedure TPasbernateTests.TearDown;
begin
  if FConnection <> nil then
    FConnection.Close();
  DeleteTree(FFolder);
end;

procedure TPasbernateTests.Run(const Sql: string);
begin
  FConnection.Exec(Sql);
end;

function TPasbernateTests.Number(const Sql: string): Int64;
var
  Statement: TDbStatement;
begin
  Result := -1;
  Statement := FConnection.Prepare(Sql);
  if Statement.Next() then
    Result := Statement.AsInteger(0);
  Statement.Close();
end;

{ The two tables, empty, on that database; a new unit of work. }
procedure TPasbernateTests.Open(const Address: string);
var
  Target: TDbTarget;
begin
  if FConnection <> nil then
    FConnection.Close();
  Target := DbParseTarget('main', Address);
  DbLoadDriver(Target.Kind);
  FOnMysql := Target.Kind = dkMysql;
  FOpened := 'sqlite';
  if Pos('@', Address) >= 0 then
    FOpened := Copy(Address, Pos('@', Address) + 1, Length(Address));
  FConnection := TDbConnection.Create('main', Target, 0, 2000);
  Run('drop table if exists pb_favourites');
  Run('create table pb_favourites (author_id integer not null, book_id integer not null)');
  Run('drop table if exists pb_books');
  Run('drop table if exists pb_authors');
  Run('drop table if exists pb_countries');
  Run('drop table if exists pb_cities');
  Run('drop table if exists pb_twins');
  if Target.Kind = dkMysql then
  begin
    Run('create table pb_countries (code varchar(8) primary key, name varchar(190), zone varchar(190)) default charset=utf8mb4');
    Run('create table pb_cities (id integer auto_increment primary key, name varchar(190), country_code varchar(8)) default charset=utf8mb4');
    Run('create table pb_twins (country_code varchar(8) not null, city_id integer not null) default charset=utf8mb4');
  end
  else
  begin
    Run('create table pb_countries (code text primary key, name text, zone text)');
    if Target.Kind = dkPostgres then
      Run('create table pb_cities (id serial primary key, name text, country_code text)')
    else
      Run('create table pb_cities (id integer primary key, name text, country_code text)');
    Run('create table pb_twins (country_code text not null, city_id integer not null)');
  end;
  if Target.Kind = dkPostgres then
  begin
    Run('create table pb_authors (id serial primary key, name text not null unique, note text, born date, '
      + 'active integer, rating double precision)');
    Run('create table pb_books (id serial primary key, title text, author_id integer, pages integer)');
  end
  else if Target.Kind = dkMysql then
  begin
    Run('create table pb_authors (id integer auto_increment primary key, name varchar(190) not null unique, '
      + 'note varchar(190), born date, active integer, rating double) default charset=utf8mb4');
    Run('create table pb_books (id integer auto_increment primary key, title varchar(190), author_id integer, '
      + 'pages integer) default charset=utf8mb4');
  end
  else
  begin
    Run('create table pb_authors (id integer primary key, name text not null unique, note text, born text, '
      + 'active integer, rating real)');
    Run('create table pb_books (id integer primary key, title text, author_id integer, pages integer)');
  end;
  NewUnitOfWork();
end;

{ What a program does at every request: a new database session, new DAOs, nothing remembered. }
procedure TPasbernateTests.NewUnitOfWork;
begin
  FDatabase := TOrmBasedb.Create();
  FDatabase.Add('main', FConnection);
  FAuthors := TAuthorDao.Create(FDatabase);
  FBooks := TBookDao.Create(FDatabase);
  FCountries := TCountryDao.Create(FDatabase);
  FCities := TCityDao.Create(FDatabase);
end;

function TPasbernateTests.Author(const Name: string; Year: Int; Rating: Float64): TAuthor;
begin
  Result := TAuthor.Create();
  Result.Name := Name;
  if Year > 0 then
    Result.Born := MakeDate(Year, 3, 9);
  Result.Rating := Rating;
  Result.Active := True;
end;

function TPasbernateTests.Book(const Title: string; AuthorId, Pages: Int64): TBook;
begin
  Result := TBook.Create();
  Result.Title := Title;
  Result.AuthorId := AuthorId;
  Result.Pages := Pages;
end;

function TPasbernateTests.Names(Found: TList<TObject>): string;
var
  Index: Int;
begin
  Result := '';
  for Index := 0 to Found.Count - 1 do
  begin
    if Index > 0 then
      Result := Result + ', ';
    if Found[Index] is TAuthor then
      Result := Result + TAuthor(Found[Index]).Name
    else
      Result := Result + TBook(Found[Index]).Title;
  end;
end;

procedure TPasbernateTests.PlanFromTheMapping;
var
  Found: TOrmPlan;
begin
  Found := OrmPlanOf(TAuthor.Create());
  AssertEquals('pb_authors', Found.Table);
  AssertEquals('main', Found.Database);
  AssertEquals('id, name, note, born, active, rating', Found.ColumnList());
  AssertEquals('id', Found.Key.Column);
  AssertTrue(Found.ColumnOf('note').EmptyIsNull);
  AssertFalse(Found.ColumnOf('Name').EmptyIsNull);
  AssertEquals(2, Found.Links.Count);
  AssertEquals('pb_favourites|author_id|book_id', Found.Links[1].Through + '|' + Found.Links[1].OwnColumn + '|' + Found.Links[1].OtherColumn);
  AssertTrue(Found.Links[0].IsList);
  AssertEquals('AuthorId', Found.Links[0].By);
  AssertEquals('Title', Found.Links[0].OrderBy);
  OrmCheckLinks(Found);
  Found := OrmPlanOf(TBook.Create());
  AssertEquals('id, title, author_id, pages', Found.ColumnList());
  AssertFalse(Found.LinkOf('author').IsList);
  OrmCheckLinks(Found);
  AssertEquals('price_cent', OrmColumnName('PriceCent'));
  AssertEquals('vat_code', OrmColumnName('VATCode'));
  AssertTrue(OrmIsSqlName('pb_authors'));
  AssertFalse(OrmIsSqlName('authors; drop table users'));
end;

function TPasbernateTests.FaultOf(const BadKey: string): string;
begin
  Result := '';
  GKeyName := BadKey;
  OrmMappingsChanged();
  try
    OrmPlanOf(TAuthor.Create());
  except
    on E: EOrmMapping do
      Result := E.Fault + '|' + E.Parts[0] + '|' + E.Parts[1] + '|' + E.Message;
  end;
  GKeyName := '';
  OrmMappingsChanged();
end;

procedure TPasbernateTests.FaultsCarryCodeAndParts;
var
  Message: string;
begin
  AssertEquals('key-not-writable|TAuthor|Code|TAuthor: the key «Code» is not a writable property of the class', FaultOf('Code'));
  AssertEquals('key-kind|TAuthor|Born|TAuthor: the key «Born» must be an integer or a text', FaultOf('Born'));
  { a missing row, in English and then in the host's language }
  Open(FFolder + '/faults.sqlite');
  Message := '';
  try
    FAuthors.Load(41, TAuthor.Create());
  except
    on E: EOrmNotFound do
      Message := E.Message;
  end;
  AssertEquals('TAuthor: no row with id = 41', Message);
  OrmUseTexts(TItalianTexts.Create());
  try
    FAuthors.Require(42);
  except
    on E: EOrmNotFound do
      Message := E.Message;
  end;
  AssertEquals('TAuthor: nessuna riga con id = 42', Message);
  { a fault the host does not translate stays in English }
  AssertEquals('key-kind|TAuthor|Born|TAuthor: the key «Born» must be an integer or a text', FaultOf('Born'));
  OrmUseTexts(nil);
  { a DAO given an object of another class }
  Message := '';
  try
    FAuthors.Save(TBook.Create());
  except
    on E: EOrmMapping do
      Message := E.Fault + ': ' + E.Message;
  end;
  AssertEquals('other-class: TAuthorDao.Save: this DAO stores TAuthor, not TBook', Message);
end;

procedure TPasbernateTests.SeedAuthors;
begin
  FAuthors.Save(Author('Calvino', 1923, 4.5));
  FAuthors.Save(Author('Morante', 1912, 4.8));
  FAuthors.Save(Author('Buzzati', 1906, 4.1));
  FAuthors.Save(Author('Calandra', 0, 0.0));
end;

procedure TPasbernateTests.Crud;
var
  Written, Found: TAuthor;
  Message: string;
begin
  Written := Author('Ginzburg', 1916, 4.25);
  AssertEquals(1, Int(FAuthors.Save(Written)));
  AssertEquals(1, Int(Written.Id));
  Found := TAuthor.Create();
  AssertTrue(FAuthors.Get(1, Found));
  AssertEquals('Ginzburg', Found.Name);
  AssertEquals(1916, Found.Born.Year);
  AssertEquals(3, Found.Born.Month);
  AssertTrue(Found.Active);
  AssertTrue(Abs(Found.Rating - 4.25) < 0.0001);
  AssertFalse(FAuthors.Get(2, Found));
  AssertTrue(FAuthors.Exists(1));
  AssertFalse(FAuthors.Exists(2));
  { an empty text declared EmptyIsNull and a date never assigned are NULL in the table }
  AssertEquals(1, Int(Number('select count(*) from pb_authors where note is null')));
  FAuthors.Save(Author('Levi', 0, 3.0));
  AssertEquals(1, Int(Number('select count(*) from pb_authors where born is null')));
  { a NULL column leaves the property as a new object has it }
  Found := TAuthor.Create();
  AssertTrue(FAuthors.Get(2, Found));
  AssertEquals(0, Found.Born.Year);
  { update writes every column; a row that is not there says so }
  Found.Note := 'Turin';
  Found.Active := False;
  AssertTrue(FAuthors.Update(Found));
  AssertEquals(1, Int(Number('select count(*) from pb_authors where note = ''Turin'' and active = 0')));
  Found.Id := 77;
  AssertFalse(FAuthors.Update(Found));
  AssertEquals(2, Int(FAuthors.Count()));
  { a unique value twice }
  Message := '';
  try
    FAuthors.Save(Author('Levi', 1919, 1.0));
  except
    on E: EOrmDuplicateKey do
      Message := 'duplicate';
  end;
  AssertEquals('duplicate', Message);
  Message := '';
  try
    FAuthors.Load(99, Found);
  except
    on E: EOrmNotFound do
      Message := E.Message;
  end;
  AssertEquals('TAuthor: no row with id = 99', Message);
  AssertTrue(FAuthors.Delete(2));
  AssertFalse(FAuthors.Delete(2));
  AssertEquals(1, Int(FAuthors.Count()));
end;

procedure TPasbernateTests.ByExample;
var
  Found: TList<TObject>;
  Sample, First: TAuthor;
begin
  SeedAuthors();
  Found := TList<TObject>.Create();
  FAuthors.FindAll(Found);
  AssertEquals(4, Found.Count);
  { the sample: what has a value is a condition }
  Sample := TAuthor.Create();
  Sample.Name := 'cal';
  Found := TList<TObject>.Create();
  FAuthors.FindFiltered(TOrmExample.Create(Sample).StartsWith().IgnoreCase().Exclude('Active'), Found);
  AssertEquals('Calandra, Calvino', Names(Found));
  Found := TList<TObject>.Create();
  FAuthors.FindFiltered(TOrmExample.Create(Sample).Contains().IgnoreCase().Exclude('Active').OrderByDescending('Id'), Found);
  AssertEquals('Calandra, Calvino', Names(Found));
  { criteria beyond the sample }
  Found := TList<TObject>.Create();
  FAuthors.FindFiltered(TOrmExample.Create(nil).WhereFloat('Rating', ocGreater, 4.2).OrderByDescending('Rating'), Found);
  AssertEquals('Morante, Calvino', Names(Found));
  Found := TList<TObject>.Create();
  FAuthors.FindFiltered(TOrmExample.Create(nil).WhereNull('Born'), Found);
  AssertEquals('Calandra', Names(Found));
  Found := TList<TObject>.Create();
  FAuthors.FindFiltered(TOrmExample.Create(nil).WhereDate('Born', ocLess, MakeDate(1913, 1, 1)).OrderBy('Born'), Found);
  AssertEquals('Buzzati, Morante', Names(Found));
  AssertEquals(2, Int(FAuthors.CountFiltered(TOrmExample.Create(nil).WhereInteger('Id', ocLessOrEqual, 2))));
  { a page: the DAO's own order (by name) }
  Found := TList<TObject>.Create();
  FAuthors.FindSome(TOrmExample.Create(nil).WhereNotNull('Born'), 1, 2, Found);
  AssertEquals('Calvino, Morante', Names(Found));
  Found := TList<TObject>.Create();
  FAuthors.FindSorted(nil, 'Rating', True, 0, 2, Found);
  AssertEquals('Morante, Calvino', Names(Found));
  First := TAuthor.Create();
  AssertTrue(FAuthors.FindFirst(TOrmExample.Create(nil).WhereText('Name', ocEqual, 'Buzzati'), First));
  AssertEquals(1906, First.Born.Year);
  AssertFalse(FAuthors.FindFirst(TOrmExample.Create(nil).WhereText('Name', ocEqual, 'Nobody'), First));
end;

procedure TPasbernateTests.Links;
var
  Found: TList<TObject>;
  Owner: TAuthor;
  Written: TBook;
begin
  SeedAuthors();
  FBooks.Save(Book('Marcovaldo', 1, 150));
  FBooks.Save(Book('Il barone rampante', 1, 280));
  FBooks.Save(Book('La Storia', 2, 660));
  FBooks.Save(Book('Anonymous', 0, 10));
  { many to one, one book and then a list with one read }
  Written := TBook.Create();
  FBooks.Load(3, Written);
  AssertTrue(FBooks.LoadReference(Written, 'Author'));
  AssertEquals('Morante', Written.Author.Name);
  Found := TList<TObject>.Create();
  FBooks.FindAll(Found);
  FBooks.LoadReferences(Found, 'Author');
  AssertEquals('Calvino', TBook(Found[0]).Author.Name);
  AssertEquals('Calvino', TBook(Found[1]).Author.Name);
  AssertTrue(TBook(Found[3]).Author = nil);
  { one to many, in the declared order }
  Owner := TAuthor.Create();
  FAuthors.Load(1, Owner);
  AssertEquals(2, FAuthors.LoadChildren(Owner, 'Books'));
  AssertEquals('Il barone rampante', Owner.Books[0].Title);
  AssertEquals('Marcovaldo', Owner.Books[1].Title);
  Found := TList<TObject>.Create();
  FAuthors.FindAll(Found);
  FAuthors.LoadChildrenOf(Found, 'Books');
  AssertEquals('Calvino, Morante, Buzzati, Calandra', Names(Found));
  AssertEquals(2, TAuthor(Found[0]).Books.Count);
  AssertEquals(1, TAuthor(Found[1]).Books.Count);
  AssertEquals(0, TAuthor(Found[2]).Books.Count);
end;

{ The titles of the books a search by criteria finds. }
function TPasbernateTests.Shown(Example: TOrmExample): string;
var
  Found: TList<TObject>;
begin
  Found := TList<TObject>.Create();
  FBooks.FindFiltered(Example, Found);
  Result := Names(Found);
end;

function TPasbernateTests.BookFault(Example: TOrmExample): string;
begin
  Result := '';
  try
    FBooks.FindFiltered(Example, TList<TObject>.Create());
  except
    on E: EOrmMapping do
      Result := E.Fault + ': ' + E.Message;
  end;
end;

{ Criteria and order through a linked object: 'Author.Name' joins the table of the authors. }
procedure TPasbernateTests.AcrossLinks;
var
  Found: TList<TObject>;
  Message: string;
  Written: TBook;
  Counts: TList<TOrmCount>;
  Index: Int;
begin
  SeedAuthors();
  FBooks.Save(Book('Marcovaldo', 1, 150));
  FBooks.Save(Book('Il barone rampante', 1, 280));
  FBooks.Save(Book('La Storia', 2, 660));
  FBooks.Save(Book('Anonymous', 0, 10));
  Found := TList<TObject>.Create();
  FBooks.FindFiltered(TOrmExample.Create(nil).WhereText('Author.Name', ocEqual, 'Calvino').OrderBy('Title'), Found);
  AssertEquals('Il barone rampante, Marcovaldo', Names(Found));
  { the objects found are whole books, as without the join }
  AssertEquals(280, Int(TBook(Found[0]).Pages));
  AssertEquals(1, Int(TBook(Found[0]).AuthorId));
  AssertTrue(TBook(Found[0]).Author = nil);
  { a criterion of the book and one of the author together }
  Found := TList<TObject>.Create();
  FBooks.FindFiltered(TOrmExample.Create(nil).WhereInteger('Pages', ocGreater, 200).WhereFloat('Author.Rating', ocLess, 4.6), Found);
  AssertEquals('Il barone rampante', Names(Found));
  { the options of the example hold for the linked column too }
  Found := TList<TObject>.Create();
  FBooks.FindFiltered(TOrmExample.Create(nil).IgnoreCase().WhereText('Author.Name', ocStartsWith, 'cal'), Found);
  AssertEquals('Marcovaldo, Il barone rampante', Names(Found));
  { an inner join: the book with no author is not there; with LeftJoin it is, and can be asked for }
  AssertEquals('', Shown(TOrmExample.Create(nil).WhereNull('Author.Name')));
  AssertEquals('Anonymous', Shown(TOrmExample.Create(nil).LeftJoin('Author').WhereNull('Author.Name')));
  AssertEquals(3, Int(FBooks.CountFiltered(TOrmExample.Create(nil).WhereNotNull('Author.Name'))));
  AssertEquals(1, Int(FBooks.CountFiltered(TOrmExample.Create(nil).WhereFloat('Author.Rating', ocGreater, 4.6))));
  { the order through the link, then a column of the book; two names, one join }
  Found := TList<TObject>.Create();
  FBooks.FindFiltered(TOrmExample.Create(nil).WhereNotNull('Author.Born').OrderByDescending('Author.Name').OrderBy('Title'), Found);
  AssertEquals('La Storia, Il barone rampante, Marcovaldo', Names(Found));
  { only the order asks for the join; a page, and the order given from outside (a table) }
  Found := TList<TObject>.Create();
  FBooks.FindSorted(TOrmExample.Create(nil).WhereInteger('AuthorId', ocGreater, 0), 'Author.Name', True, 0, 2, Found);
  AssertEquals('La Storia, Marcovaldo', Names(Found));
  Found := TList<TObject>.Create();
  FBooks.FindSome(TOrmExample.Create(nil).WhereInteger('AuthorId', ocGreater, 0).OrderBy('Author.Rating').OrderByDescending('Pages'), 1, 2, Found);
  AssertEquals('Marcovaldo, La Storia', Names(Found));
  { managed objects too }
  Found := TList<TObject>.Create();
  FBooks.Query(TOrmExample.Create(nil).WhereText('Author.Name', ocEqual, 'Morante'), Found);
  AssertEquals('La Storia', Names(Found));
  AssertTrue(FBooks.Find(3) = Found[0]);
  { Fetch: the author comes with each book, in the same statement; no author, no object }
  Found := TList<TObject>.Create();
  FBooks.FindFiltered(TOrmExample.Create(nil).Fetch('Author').OrderBy('Title'), Found);
  AssertEquals('Anonymous, Il barone rampante, La Storia, Marcovaldo', Names(Found));
  AssertTrue(TBook(Found[0]).Author = nil);
  AssertEquals('Calvino', TBook(Found[1]).Author.Name);
  AssertEquals(1923, TBook(Found[1]).Author.Born.Year);
  AssertTrue(Abs(TBook(Found[2]).Author.Rating - 4.8) < 0.0001);
  AssertEquals('Morante', TBook(Found[2]).Author.Name);
  { detached objects share nothing: two books, two authors }
  AssertTrue(TBook(Found[1]).Author <> TBook(Found[3]).Author);
  { with a criterion and an order on the same link: still one join; a page; the first }
  Found := TList<TObject>.Create();
  FBooks.FindSome(TOrmExample.Create(nil).Fetch('Author').WhereFloat('Author.Rating', ocGreater, 4.0).OrderBy('Author.Name')
    .OrderByDescending('Pages'), 0, 2, Found);
  AssertEquals('Il barone rampante, Marcovaldo', Names(Found));
  AssertEquals('Calvino', TBook(Found[1]).Author.Name);
  Written := TBook.Create();
  AssertTrue(FBooks.FindFirst(TOrmExample.Create(nil).Fetch('Author').WhereText('Title', ocEqual, 'La Storia'), Written));
  AssertEquals('Morante', Written.Author.Name);
  { managed: the same author object for the two books, and it is the one the session gives }
  NewUnitOfWork();
  Found := TList<TObject>.Create();
  FBooks.Query(TOrmExample.Create(nil).Fetch('Author').WhereInteger('AuthorId', ocEqual, 1), Found);
  AssertEquals(2, Found.Count);
  AssertTrue(TBook(Found[0]).Author = TBook(Found[1]).Author);
  AssertTrue(FAuthors.Find(1) = TBook(Found[0]).Author);
  { "or": a group of alternatives is one condition among the others }
  NewUnitOfWork();
  Found := TList<TObject>.Create();
  FBooks.FindFiltered(TOrmExample.Create(nil).WhereInteger('Pages', ocGreater, 100)
    .AnyOf(TOrmExample.Create(nil).WhereText('Title', ocStartsWith, 'Marco').WhereText('Author.Name', ocEqual, 'Morante')).OrderBy('Title'), Found);
  AssertEquals('La Storia, Marcovaldo', Names(Found));
  { two groups; the case of a group; an empty group adds nothing }
  Found := TList<TObject>.Create();
  FBooks.FindFiltered(TOrmExample.Create(nil)
    .AnyOf(TOrmExample.Create(nil).IgnoreCase().WhereText('Title', ocContains, 'STORIA').WhereText('Title', ocContains, 'BARONE'))
    .AnyOf(TOrmExample.Create(nil).WhereInteger('Pages', ocLess, 300).WhereNull('Author.Name'))
    .AnyOf(TOrmExample.Create(nil)), Found);
  AssertEquals('Il barone rampante', Names(Found));
  AssertEquals(2, Int(FBooks.CountFiltered(TOrmExample.Create(nil)
    .AnyOf(TOrmExample.Create(nil).WhereInteger('Pages', ocLess, 100).WhereText('Author.Name', ocEqual, 'Calvino')))));
  AssertEquals(3, Int(FBooks.CountFiltered(TOrmExample.Create(nil).LeftJoin('Author')
    .AnyOf(TOrmExample.Create(nil).WhereInteger('Pages', ocLess, 100).WhereText('Author.Name', ocEqual, 'Calvino')))));
  AssertEquals('group-only-criteria: TBookDao: a group of alternatives (AnyOf) carries criteria only: no sample, order, Fetch, LeftJoin or group inside',
    BookFault(TOrmExample.Create(nil).AnyOf(TOrmExample.Create(nil).OrderBy('Title'))));
  { projections: how many books for each author, the books with no author, if they are kept, first }
  Counts := TList<TOrmCount>.Create();
  FBooks.CountBy(nil, 'Author.Name', Counts);
  AssertEquals(2, Counts.Count);
  AssertEquals('Calvino=2', Counts[0].Text() + '=' + IntToStr(Counts[0].Count));
  Counts := TList<TOrmCount>.Create();
  FBooks.CountBy(TOrmExample.Create(nil).LeftJoin('Author'), 'Author.Name', Counts);
  Message := '';
  for Index := 0 to Counts.Count - 1 do
    if Counts[Index].IsNull then
      Message := Message + '(none)=' + IntToStr(Counts[Index].Count) + ';'
    else
      Message := Message + Counts[Index].Text() + '=' + IntToStr(Counts[Index].Count) + ';';
  AssertEquals('(none)=1;Calvino=2;Morante=1;', Message);
  Counts := TList<TOrmCount>.Create();
  FBooks.CountBy(TOrmExample.Create(nil).WhereInteger('Pages', ocGreater, 100), 'AuthorId', Counts);
  AssertEquals(2, Counts.Count);
  AssertEquals('1=2', Counts[0].Text() + '=' + IntToStr(Counts[0].Count));
  AssertEquals('2=1', Counts[1].Text() + '=' + IntToStr(Counts[1].Count));
  { sums: all, some, none }
  AssertEquals(1100, Int(FBooks.SumOf(nil, 'Pages')));
  AssertEquals(430, Int(FBooks.SumOf(TOrmExample.Create(nil).WhereText('Author.Name', ocEqual, 'Calvino'), 'Pages')));
  AssertEquals(0, Int(FBooks.SumOf(TOrmExample.Create(nil).WhereInteger('Pages', ocGreater, 9000), 'Pages')));
  AssertTrue(Abs(FAuthors.SumFloatOf(TOrmExample.Create(nil).WhereNotNull('Born'), 'Rating') - 13.4) < 0.0001);
  AssertTrue(Abs(FBooks.SumFloatOf(nil, 'Author.Rating') - 13.8) < 0.0001);
  AssertTrue(Abs(FBooks.SumFloatOf(nil, 'Pages') - 1100) < 0.0001);
  Message := '';
  try
    FBooks.SumOf(nil, 'Title');
  except
    on E: EOrmMapping do
      Message := E.Fault + ': ' + E.Message;
  end;
  AssertEquals('sum-not-number: TBookDao.SumOf: the property «Title» of TBook is not a number of the kind asked for', Message);
  Message := '';
  try
    FAuthors.SumOf(nil, 'Rating');
  except
    on E: EOrmMapping do
      Message := E.Fault;
  end;
  AssertEquals('sum-not-number', Message);
  { a list is not fetched this way }
  Message := '';
  try
    FAuthors.FindFiltered(TOrmExample.Create(nil).Fetch('Books'), TList<TObject>.Create());
  except
    on E: EOrmMapping do
      Message := E.Fault + ': ' + E.Message;
  end;
  AssertEquals('no-reference-declared', Copy(Message, 0, 21));
  { what is refused }
  AssertEquals('path-through-list: TBookDao: criterion: «Author.Books.Title» goes through the list «Books»: only a linked object (Reference) can be crossed',
    BookFault(TOrmExample.Create(nil).WhereText('Author.Books.Title', ocEqual, 'x')));
  AssertEquals('path-no-link: TBookDao: criterion: «Writer.Name»: the class TBook has no linked object «Writer» (declare it with Reference)',
    BookFault(TOrmExample.Create(nil).WhereText('Writer.Name', ocEqual, 'x')));
  AssertEquals('no-column-for: TBookDao: order: the class TAuthor has no column for the property «Surname»',
    BookFault(TOrmExample.Create(nil).OrderBy('Author.Surname')));
  AssertEquals('criterion-type: TBookDao: the criterion on the property «Rating» of TAuthor has a value of another type',
    BookFault(TOrmExample.Create(nil).WhereText('Author.Rating', ocEqual, 'x')));
  Message := '';
  try
    FAuthors.FindFiltered(TOrmExample.Create(nil).WhereText('Books.Title', ocEqual, 'x'), TList<TObject>.Create());
  except
    on E: EOrmMapping do
      Message := E.Fault + ': ' + E.Message;
  end;
  AssertEquals('path-through-list: TAuthorDao: criterion: «Books.Title» goes through the list «Books»: only a linked object (Reference) can be crossed',
    Message);
end;

procedure TPasbernateTests.RenameWork;
begin
  FWorkAuthor.Name := 'Italo Calvino';
end;

procedure TPasbernateTests.FailingWork;
begin
  FWorkAuthor.Name := 'Never written';
  raise Exception.Create('stop');
end;

procedure TPasbernateTests.Session;
var
  First, Again: TAuthor;
  Found: TList<TObject>;
  Message: string;
begin
  SeedAuthors();
  { the same row is the same object }
  First := TAuthor(FAuthors.Find(1));
  Again := TAuthor(FAuthors.Find(1));
  AssertTrue(First = Again);
  AssertTrue(FAuthors.Find(99) = nil);
  AssertTrue(FAuthors.Contains(First));
  AssertEquals(1, OrmIdentityMapOf(FDatabase).Count());
  { Flush writes only what changed: a column changed behind the session's back survives }
  Run('update pb_authors set note = ''behind'' where id = 1');
  First.Rating := 5.0;
  AssertEquals('TAuthor 1 (Rating)', OrmIdentityMapOf(FDatabase).Unwritten());
  AssertEquals(1, FAuthors.Flush());
  AssertEquals(0, FAuthors.Flush());
  AssertEquals(1, Int(Number('select count(*) from pb_authors where id = 1 and note = ''behind'' and rating > 4.9')));
  AssertEquals('', OrmIdentityMapOf(FDatabase).Unwritten());
  AssertTrue(FAuthors.Refresh(First));
  AssertEquals('behind', First.Note);
  { the end of a transaction writes; a failed one forgets }
  FWorkAuthor := First;
  FDatabase.Transact('main', @RenameWork);
  AssertEquals(1, Int(Number('select count(*) from pb_authors where name = ''Italo Calvino''')));
  Message := '';
  try
    FDatabase.Transact('main', @FailingWork);
  except
    on E: Exception do
      Message := E.Message;
  end;
  AssertEquals('stop', Message);
  AssertEquals(0, Int(Number('select count(*) from pb_authors where name = ''Never written''')));
  AssertEquals(0, OrmIdentityMapOf(FDatabase).Count());
  { new, removed, and found by a query }
  Again := Author('Sciascia', 1921, 4.4);
  AssertTrue(FAuthors.Persist(Again) > 0);
  AssertTrue(FAuthors.Contains(Again));
  Found := TList<TObject>.Create();
  FAuthors.Query(TOrmExample.Create(nil).WhereFloat('Rating', ocGreater, 4.3), Found);
  AssertEquals('Italo Calvino, Morante, Sciascia', Names(Found));
  AssertTrue(Found[2] = Again);
  FAuthors.Remove(Again);
  AssertFalse(FAuthors.Contains(Again));
  AssertEquals('TAuthor ' + IntToStr(Again.Id) + ' (to remove)', OrmIdentityMapOf(FDatabase).Unwritten());
  AssertEquals(1, FAuthors.Flush());
  AssertEquals(0, Int(Number('select count(*) from pb_authors where name = ''Sciascia''')));
  { a managed row that someone else removed }
  First := TAuthor(FAuthors.Require(2));
  Run('delete from pb_authors where id = 2');
  First.Note := 'gone';
  Message := '';
  try
    FAuthors.Flush();
  except
    on E: EOrmNotFound do
      Message := E.Message;
  end;
  AssertEquals('TAuthor: the row with id = 2 is no longer there: what changed in the object cannot be written', Message);
  FAuthors.Clear();
  AssertEquals(0, OrmIdentityMapOf(FDatabase).Count());
end;

procedure TPasbernateTests.CascadeWork;
var
  Owner: TAuthor;
begin
  Owner := Author('Deledda', 1871, 4.0);
  Owner.Books.Add(Book('Canne al vento', 0, 240));
  Owner.Books.Add(Book('Elias Portolu', 0, 210));
  FAuthors.Persist(Owner);
  FWorkAuthor := Owner;
end;

procedure TPasbernateTests.OrphanWork;
begin
  FWorkAuthor.Books.Delete(0);
  FWorkAuthor.Books[0].Pages := 999;
  FWorkAuthor.Books.Add(Book('Cenere', 0, 180));
end;

procedure TPasbernateTests.Cascade;
var
  Owner: TAuthor;
begin
  GCascade := 'all';
  OrmMappingsChanged();
  GOrphans := True;
  OrmMappingsChanged();
  NewUnitOfWork();
  { the owner is born, and its books with it, each with the owner's key }
  FDatabase.Transact('main', @CascadeWork);
  Owner := FWorkAuthor;
  AssertTrue(Owner.Id > 0);
  AssertEquals(2, Int(Number('select count(*) from pb_books where author_id = ' + IntToStr(Owner.Id))));
  { in another unit of work: one book leaves the list, one changes, one is new }
  NewUnitOfWork();
  FWorkAuthor := TAuthor(FAuthors.Require(Owner.Id));
  AssertEquals(2, FAuthors.LoadChildren(FWorkAuthor, 'Books'));
  AssertEquals('Canne al vento', FWorkAuthor.Books[0].Title);
  FDatabase.Transact('main', @OrphanWork);
  AssertEquals(0, Int(Number('select count(*) from pb_books where title = ''Canne al vento''')));
  AssertEquals(1, Int(Number('select count(*) from pb_books where title = ''Elias Portolu'' and pages = 999')));
  AssertEquals(1, Int(Number('select count(*) from pb_books where title = ''Cenere'' and author_id = ' + IntToStr(Owner.Id))));
  { cascade «all»: removing the owner removes its rows }
  FAuthors.Remove(FWorkAuthor);
  FAuthors.Flush();
  AssertEquals(0, Int(Number('select count(*) from pb_books')));
  AssertEquals(0, Int(Number('select count(*) from pb_authors')));
  GCascade := '';
  OrmMappingsChanged();
  GOrphans := False;
  OrmMappingsChanged();
end;

{ The message of the "stale" error of a write: Update for a detached object, Flush for a managed one. }
function TPasbernateTests.StaleOf(Books: TOrmDao; Given: TBook; Managed: Boolean): string;
begin
  Result := '';
  try
    if Managed then
      Books.Flush()
    else
      Books.Update(Given);
  except
    on E: EOrmStale do
      Result := E.Message;
  end;
end;

function TPasbernateTests.Titles(Books: TList<TBook>): string;
var
  Index: Int;
begin
  Result := '';
  for Index := 0 to Books.Count - 1 do
  begin
    if Index > 0 then
      Result := Result + ', ';
    Result := Result + Books[Index].Title;
  end;
end;

function TPasbernateTests.Shelf(Query: TOrmHql): string;
var
  Found: TList<TObject>;
  Index: Int;
begin
  Found := TList<TObject>.Create();
  Query.List(Found);
  Result := '';
  for Index := 0 to Found.Count - 1 do
  begin
    if Index > 0 then
      Result := Result + ', ';
    Result := Result + TBook(Found[Index]).Title;
  end;
end;

function TPasbernateTests.Writers(Query: TOrmHql): string;
var
  Found: TList<TObject>;
begin
  Found := TList<TObject>.Create();
  Query.List(Found);
  Result := Names(Found);
end;

function TPasbernateTests.QueryFault(const Text: string): string;
begin
  Result := '';
  try
    FBooks.CreateQuery(Text);
  except
    on E: EOrmMapping do
      Result := E.Fault + ': ' + E.Message;
  end;
end;

{ The query language: a text about classes and properties, translated with the mapping. }
procedure TPasbernateTests.QueryLanguage;
var
  Found: TList<TObject>;
  Query: TOrmHql;
  Message: string;
begin
  SeedAuthors();
  AssertTrue(FBooks.Save(Book('Il barone', 1, 10)) > 0);
  AssertTrue(FBooks.Save(Book('Il visconte', 1, 20)) > 0);
  AssertTrue(FBooks.Save(Book('La storia', 2, 30)) > 0);
  AssertTrue(FBooks.Save(Book('Anonimo', 0, 5)) > 0);
  NewUnitOfWork();
  { the class alone, with or without an alias; the words in any case }
  AssertEquals('Il barone, Il visconte, La storia, Anonimo', Shelf(FBooks.CreateQuery('from TBook')));
  AssertEquals('La storia, Il visconte', Shelf(FBooks.CreateQuery('FROM tbook b WHERE b.pages > 10 ORDER BY b.title DESC')));
  AssertEquals('Il barone', Shelf(FBooks.CreateQuery('from TBook where Title like ''Il %'' and Pages between 5 and 15')));
  { through a linked object; a parameter by name, twice the same }
  AssertEquals('Il visconte, Il barone', Shelf(FBooks.CreateQuery('from TBook as b where b.Author.Name = :name order by b.Pages desc')
    .SetText('name', 'Calvino')));
  AssertEquals('Il barone, La storia', Shelf(FBooks.CreateQuery('from TBook b where b.Pages = :n or b.id = :N - 7').SetInteger('n', 99)
    .SetInteger('N', 10)));
  { and, or, not, parentheses }
  AssertEquals('Il visconte', Shelf(FBooks.CreateQuery('from TBook b where not (b.Pages < 20 or b.Author.Name = ''Morante'')')));
  AssertEquals('Il barone, Il visconte, Anonimo', Shelf(FBooks.CreateQuery(
    'from TBook b where (b.Pages <= 10 and (b.Title != ''x'' or b.Pages <> 5)) or (b.Pages >= 20 and b.Pages < 30)')));
  { in, not in, with numbers and parameters }
  AssertEquals('Anonimo, Il barone, La storia', Shelf(FBooks.CreateQuery('from TBook b where b.Pages in (10, 30, :more) order by b.Pages')
    .SetInteger('more', 5)));
  AssertEquals('Il visconte', Shelf(FBooks.CreateQuery('from TBook b where b.Pages not in (10) and b.Author.id = 1')));
  AssertEquals('La storia, Anonimo', Shelf(FBooks.CreateQuery('from TBook b where b.id >= 3 and b.Title not like ''Il%''')));
  AssertEquals('Il visconte, La storia', Shelf(FBooks.CreateQuery('from TBook b where b.Pages not between 0 and 10')));
  { a path through a link is an inner join: a book with no author is lost, also when only the order goes through it }
  AssertEquals('Il barone, Il visconte, La storia', Shelf(FBooks.CreateQuery(
    'from TBook b order by coalesce(b.Author.Name, ''zzz''), b.Title')));
  AssertEquals(3, Int(FBooks.CreateQuery('from TBook b order by b.Author.Name').Count()));
  AssertEquals('', Shelf(FBooks.CreateQuery('from TBook b where b.Author.Name is null')));
  AssertEquals('Calandra', Writers(FAuthors.CreateQuery('from TAuthor a where a.Born is null')));
  AssertEquals('', Writers(FAuthors.CreateQuery('from TAuthor a where a.Note is not null')));
  { arithmetic and functions }
  AssertEquals('Il visconte, La storia', Shelf(FBooks.CreateQuery('from TBook b where b.Pages * 2 + 1 > 40')));
  AssertEquals('Il barone, Anonimo', Shelf(FBooks.CreateQuery('from TBook b where -b.Pages > -(4 + 8)')));
  AssertEquals('La storia, Anonimo', Shelf(FBooks.CreateQuery('from TBook b where length(b.Title) = 7 or upper(b.Title) = ''LA STORIA''')));
  AssertEquals('Il visconte', Shelf(FBooks.CreateQuery('from TBook b where lower(trim(b.Title)) like :piece').SetText('piece', '%visc%')));
  { numbers with decimals, Booleans, dates }
  AssertEquals('Calvino, Morante', Writers(FAuthors.CreateQuery('from TAuthor a where a.Rating > 4.2 and a.Active = true order by a.Rating')));
  AssertEquals('Calvino, Morante, Buzzati', Writers(FAuthors.CreateQuery('from TAuthor a where a.Rating >= 4')));
  AssertEquals('', Writers(FAuthors.CreateQuery('from TAuthor a where a.Active = :flag').SetBoolean('flag', False)));
  AssertEquals('Morante, Buzzati', Writers(FAuthors.CreateQuery('from TAuthor a where a.Born < :day').SetDate('day', MakeDate(1915, 1, 1))));
  AssertEquals('Morante', Writers(FAuthors.CreateQuery('from TAuthor a where a.Rating > :least').SetFloat('least', 4.6)));
  { a quote inside a text is a quote, and nothing else }
  AssertEquals('', Shelf(FBooks.CreateQuery('from TBook where Title = ''L''''una'' or Title = ''x'''' or ''''1''''=''''1''')));
  { pages, the first one, the count }
  Query := FBooks.CreateQuery('from TBook order by Pages');
  AssertEquals('Il barone, Il visconte', Shelf(Query.SetFirst(1).SetMax(2)));
  AssertEquals('Il barone', TBook(Query.First()).Title);
  AssertEquals(4, Int(Query.Count()));
  AssertEquals('La storia', Shelf(FBooks.CreateQuery('from TBook order by Pages').SetFirst(3)));
  AssertTrue(FBooks.CreateQuery('from TBook where Pages > 1000').First() = nil);
  AssertEquals(2, Int(FBooks.CreateQuery('from TBook b where b.Author.Name = ''Calvino''').Count()));
  { the objects are the ones the session manages, and they came together }
  NewUnitOfWork();
  Found := TList<TObject>.Create();
  FBooks.CreateQuery('from TBook b where b.Pages >= 10 order by b.Pages').List(Found);
  AssertEquals(3, Found.Count);
  AssertTrue(Found[0] = FBooks.Find(1));
  AssertEquals(3, FBooks.Need(Found[2], 'Author'));
  AssertEquals('Calvino', TBook(Found[1]).Author.Name);
  { the queries the class declares with a name: read once, used any number of times }
  AssertEquals('Il visconte, La storia', Shelf(FBooks.NamedQuery('longerthan').SetInteger('pages', 15)));
  AssertEquals('La storia', Shelf(FBooks.NamedQuery('LongerThan').SetInteger('pages', 25)));
  AssertEquals('Calvino:30|Morante:30|', Table(FBooks.NamedQuery('pagesByAuthor')));
  Message := '';
  try
    FBooks.NamedQuery('shorterThan');
  except
    on E: EOrmMapping do
      Message := E.Message;
  end;
  AssertEquals('TBookDao.NamedQuery: the class TBook declares no query named «shorterThan»', Message);
  { one that does not hold is said where the mappings are checked: with the name of the query }
  GBrokenQuery := 'from TBook b where b.Titel = 1';
  OrmMappingsChanged();
  Message := '';
  try
    OrmCheckLinks(OrmPlanOf(TBook.Create()));
  except
    on E: EOrmMapping do
      Message := E.Fault + ': ' + E.Message;
  end;
  AssertEquals('named-query: TBook: the query «broken»: query, column 20: the class TBook has no property «Titel»', Message);
  GBrokenQuery := 'from TBook where';
  OrmMappingsChanged();
  Message := '';
  try
    OrmPlanOf(TBook.Create());
  except
    on E: EOrmMapping do
      Message := E.Message;
  end;
  GBrokenQuery := '';
  OrmMappingsChanged();
  AssertEquals('TBook: the query «broken»: query, column 17: expected a value (a property, a number, a text, a parameter), found the end of the query',
    Message);
  { what does not hold is said with the column }
  AssertEquals('hql-syntax: query, column 17: expected a value (a property, a number, a text, a parameter), found the end of the query',
    QueryFault('from TBook where'));
  AssertEquals('hql-syntax: query, column 1: expected «from», found «upsert»', QueryFault('upsert TBook set Pages = 1'));
  AssertEquals('hql-syntax: query, column 25: expected the end of the query, found «)»', QueryFault('from TBook where id = 1 )'));
  AssertEquals('hql-syntax: query, column 24: expected the closing quote, found the end of the query', QueryFault('from TBook where Title=''x'));
  AssertEquals('hql-wrong-class: TBookDao: the query is about TAuthor, not about TBook', QueryFault('from TAuthor'));
  AssertEquals('hql-no-property: query, column 20: the class TBook has no property «Titel»', QueryFault('from TBook b where b.Titel = 1'));
  AssertEquals('hql-no-property: query, column 20: the class TAuthor has no property «Nome»', QueryFault('from TBook b where b.Author.Nome = 1'));
  AssertEquals('hql-type: query, column 30: an integer and a text do not go together', QueryFault('from TBook b where b.Pages = ''x'''));
  AssertEquals('hql-type: query, column 30: an integer and a text do not go together', QueryFault('from TBook b where b.Pages = b.Title'));
  AssertEquals('hql-not-condition: query, column 20: a condition is expected here (a comparison, like, in, between, is null)',
    QueryFault('from TBook b where b.Pages'));
  AssertEquals('hql-entity-path: query, column 20: «Author» is a linked object, not a value: name one of its properties',
    QueryFault('from TBook b where b.Author > 1'));
  AssertEquals('hql-null-compare: query, column 28: null is tested with «is null» and «is not null»', QueryFault('from TBook b where b.Pages = null'));
  AssertEquals('hql-unknown-function: query, column 20: unknown function «foo» (there are lower, upper, trim, length, concat, substring, left, right, locate, '
    + 'position, replace, pad, repeat, coalesce, ifnull, nullif, least, greatest, abs, mod, sign, sqrt, power, floor, ceiling, round, cast, str, '
    + 'extract, year, month, day, hour, minute, second, size)',
    QueryFault('from TBook b where foo(b.Title) = 1'));
  Message := '';
  try
    FAuthors.CreateQuery('from TAuthor a where a.Books.Title = ''x''');
  except
    on E: EOrmMapping do
      Message := E.Message;
  end;
  AssertEquals('query, column 22: «Books» is a list: a dot cannot cross it', Message);
  { a parameter with no value, a value for a parameter that is not there }
  Message := '';
  try
    FBooks.CreateQuery('from TBook where Title = :name').List(Found);
  except
    on E: EOrmMapping do
      Message := E.Message;
  end;
  AssertEquals('the parameter «:name» of the query has no value', Message);
  Message := '';
  try
    FBooks.CreateQuery('from TBook where Title = :name').SetText('nome', 'x');
  except
    on E: EOrmMapping do
      Message := E.Message;
  end;
  AssertEquals('the query has no parameter «:nome»', Message);
  { the type of a parameter is checked when it has a value }
  Message := '';
  try
    FBooks.CreateQuery('from TBook where Pages = :pages').SetText('pages', 'x').List(Found);
  except
    on E: EOrmMapping do
      Message := E.Message;
  end;
  AssertEquals('query, column 26: an integer and a text do not go together', Message);
end;

{ Need: a link loaded when asked for, for all the objects of the same search at once, and once. }
procedure TPasbernateTests.NeedLoadsTogether;
var
  Shelf, Writers: TList<TObject>;
  First, Lonely, Alone: TAuthor;
  Index: Int;
  Message: string;
begin
  SeedAuthors();
  AssertTrue(FBooks.Save(Book('Il barone', 1, 10)) > 0);
  AssertTrue(FBooks.Save(Book('Il visconte', 1, 20)) > 0);
  AssertTrue(FBooks.Save(Book('La storia', 2, 30)) > 0);
  AssertTrue(FBooks.Save(Book('Anonimo', 0, 5)) > 0);
  Run('insert into pb_favourites (author_id, book_id) values (2, 1)');
  NewUnitOfWork();
  { a linked object: asked for one book, loaded for the four of the search; then it is there }
  Shelf := TList<TObject>.Create();
  FBooks.Query(nil, Shelf);
  AssertEquals(4, Shelf.Count);
  AssertTrue(TBook(Shelf[2]).Author = nil);
  AssertEquals(4, FBooks.Need(Shelf[0], 'Author'));
  AssertEquals('Calvino|Calvino|Morante', TBook(Shelf[0]).Author.Name + '|' + TBook(Shelf[1]).Author.Name + '|' + TBook(Shelf[2]).Author.Name);
  AssertTrue(TBook(Shelf[0]).Author = TBook(Shelf[1]).Author);
  AssertTrue(TBook(Shelf[3]).Author = nil);
  for Index := 0 to 3 do
    AssertEquals(0, FBooks.Need(Shelf[Index], 'Author'));
  { a list: the same, and a list found empty is not read again }
  Writers := TList<TObject>.Create();
  FAuthors.Query(nil, Writers);
  AssertEquals(4, Writers.Count);
  First := nil;
  Lonely := nil;
  for Index := 0 to Writers.Count - 1 do
    if TAuthor(Writers[Index]).Id = 1 then
      First := TAuthor(Writers[Index])
    else if TAuthor(Writers[Index]).Id = 3 then
      Lonely := TAuthor(Writers[Index]);
  AssertEquals(4, FAuthors.Need(Lonely, 'Books'));
  AssertEquals(2, First.Books.Count);
  AssertEquals(0, Lonely.Books.Count);
  AssertTrue(First.Books[0] = Shelf[0]);
  Run('insert into pb_books (title, author_id, pages) values (''Behind'', 3, 1)');
  AssertEquals(0, FAuthors.Need(Lonely, 'Books'));
  AssertEquals(0, Lonely.Books.Count);
  { many to many too; and a list loaded by hand counts as there }
  NewUnitOfWork();
  Writers := TList<TObject>.Create();
  FAuthors.Query(nil, Writers);
  FAuthors.LoadChildren(Writers[0], 'Favourites');
  AssertEquals(3, FAuthors.Need(Writers[1], 'Favourites'));
  AssertEquals(0, FAuthors.Need(Writers[0], 'Favourites'));
  Message := '';
  for Index := 0 to Writers.Count - 1 do
    if TAuthor(Writers[Index]).Favourites.Count > 0 then
      Message := Message + IntToStr(TAuthor(Writers[Index]).Id) + ':' + Titles(TAuthor(Writers[Index]).Favourites);
  AssertEquals('2:Il barone', Message);
  { an object that came alone is loaded alone; a detached one cannot be asked }
  NewUnitOfWork();
  Alone := TAuthor(FAuthors.Require(1));
  AssertEquals(1, FAuthors.Need(Alone, 'Books'));
  AssertEquals(2, Alone.Books.Count);
  Alone := TAuthor.Create();
  AssertTrue(FAuthors.Get(1, Alone));
  Message := '';
  try
    FAuthors.Need(Alone, 'Books');
  except
    on E: Exception do
      Message := E.Message;
  end;
  AssertTrue(Message, Pos('Need', Message) >= 0);
end;

{ Many to many: the favourite books of an author, through a table with no class. }
procedure TPasbernateTests.ManyToMany;
var
  First, Second, Fresh: TAuthor;
  Both: TList<TObject>;
  Shared: TBook;
  Message: string;
  Index: Int;
begin
  SeedAuthors();
  AssertTrue(FBooks.Save(Book('Zeno', 0, 300)) > 0);
  AssertTrue(FBooks.Save(Book('Agostino', 0, 120)) > 0);
  AssertTrue(FBooks.Save(Book('Menzogna', 0, 700)) > 0);
  Run('insert into pb_favourites (author_id, book_id) values (1, 1)');
  Run('insert into pb_favourites (author_id, book_id) values (1, 3)');
  Run('insert into pb_favourites (author_id, book_id) values (2, 3)');
  { read for one, in the order declared; read for many in one statement; detached objects }
  First := TAuthor.Create();
  AssertTrue(FAuthors.Get(1, First));
  AssertEquals(2, FAuthors.LoadChildren(First, 'Favourites'));
  AssertEquals('Menzogna, Zeno', Titles(First.Favourites));
  Both := TList<TObject>.Create();
  FAuthors.FindAll(Both);
  FAuthors.LoadChildrenOf(Both, 'Favourites');
  Message := '';
  for Index := 0 to Both.Count - 1 do
    if TAuthor(Both[Index]).Favourites.Count > 0 then
      Message := Message + IntToStr(TAuthor(Both[Index]).Id) + ': ' + Titles(TAuthor(Both[Index]).Favourites) + '; ';
  AssertEquals(4, Both.Count);
  AssertTrue(Message, (Message = '1: Menzogna, Zeno; 2: Menzogna; ') or (Message = '2: Menzogna; 1: Menzogna, Zeno; '));
  { the session: the same book is the same object in two lists; a book that enters a list is a
    row in the middle, one that leaves is a row less; the books are not written }
  NewUnitOfWork();
  First := TAuthor(FAuthors.Require(1));
  Second := TAuthor(FAuthors.Require(2));
  FAuthors.LoadChildren(First, 'Favourites');
  FAuthors.LoadChildren(Second, 'Favourites');
  AssertTrue(First.Favourites[0] = Second.Favourites[0]);
  Shared := TBook(FBooks.Require(2));
  Second.Favourites.Add(Shared);
  Second.Favourites.Add(Shared);
  First.Favourites.Delete(1);
  AssertEquals(2, FAuthors.Flush());
  AssertEquals(0, FAuthors.Flush());
  AssertEquals(1, Int(Number('select count(*) from pb_favourites where author_id = 1')));
  AssertEquals(1, Int(Number('select count(*) from pb_favourites where author_id = 2 and book_id = 2')));
  AssertEquals(3, Int(Number('select count(*) from pb_favourites')));
  AssertEquals(3, Int(Number('select count(*) from pb_books')));
  { a list never loaded is not touched; a new object has its list known, empty }
  NewUnitOfWork();
  Second := TAuthor(FAuthors.Require(2));
  Second.Note := 'changed';
  AssertEquals(1, FAuthors.Flush());
  AssertEquals(2, Int(Number('select count(*) from pb_favourites where author_id = 2')));
  Fresh := Author('Ginzburg', 1916, 4.6);
  Fresh.Favourites.Add(TBook(FBooks.Require(1)));
  AssertTrue(FAuthors.Persist(Fresh) > 0);
  AssertEquals(1, Int(Number('select count(*) from pb_favourites where author_id = ' + IntToStr(Fresh.Id) + ' and book_id = 1')));
  { a book with no row cannot go in the middle }
  Fresh.Favourites.Add(Book('Unsaved', 0, 1));
  Message := '';
  try
    FAuthors.Flush();
  except
    on E: Exception do
      Message := E.Message;
  end;
  AssertEquals('TAuthor.Favourites: an object TBook in the list has no row yet: save it before Flush', Message);
  Fresh.Favourites.Delete(1);
  { removing the owner removes its rows in the middle, not the books }
  FAuthors.Remove(Fresh);
  AssertEquals(1, FAuthors.Flush());
  AssertEquals(0, Int(Number('select count(*) from pb_favourites where author_id = ' + IntToStr(Fresh.Id))));
  AssertEquals(3, Int(Number('select count(*) from pb_books')));
  { declarations that do not stand }
  GThrough := 'no; drop';
  OrmMappingsChanged();
  NewUnitOfWork();
  AssertEquals('bad-through|TAuthor|Favourites|TAuthor.Favourites: the table in the middle and its two columns must be SQL names (letters, digits and underscores)',
    FaultOf(''));
  GThrough := 'pb_favourites';
  OrmMappingsChanged();
  GThroughCascade := True;
  OrmMappingsChanged();
  AssertEquals('through-no-cascade|TAuthor|Favourites|TAuthor.Favourites: a many-to-many list has no cascade: its items are never written', FaultOf(''));
  GThroughCascade := False;
  OrmMappingsChanged();
end;

{ The message of a write refused on a read-only class. }
function TPasbernateTests.Refused(const What: string; Given: TBook): string;
begin
  Result := '';
  try
    if What = 'Save' then
      FBooks.Save(Given)
    else if What = 'Update' then
      FBooks.Update(Given)
    else if What = 'Delete' then
      FBooks.Delete(Given.Id)
    else
      FBooks.Remove(Given);
  except
    on E: Exception do
      Result := E.Message;
  end;
end;

{ A class that is only read, and a Boolean stored as two texts. }
procedure TPasbernateTests.ReadOnlyAndTexts;
var
  Fixed: TBook;
  Read, Sample: TAuthor;
  Found: TList<TObject>;
  Counts: TList<TOrmCount>;
  Message: string;
begin
  { read-only: nothing writes, by hand or through the session }
  Run('insert into pb_books (title, author_id, pages) values (''Fixed'', 0, 10)');
  GReadOnly := True;
  OrmMappingsChanged();
  NewUnitOfWork();
  Fixed := TBook(FBooks.Require(1));
  AssertEquals('Fixed', Fixed.Title);
  Fixed.Title := 'Changed';
  AssertEquals('', OrmIdentityMapOf(FDatabase).Unwritten());
  AssertEquals(0, FBooks.Flush());
  AssertEquals('TBook is read-only: Remove is refused', Refused('Remove', Fixed));
  AssertEquals('TBook is read-only: Update is refused', Refused('Update', Fixed));
  AssertEquals('TBook is read-only: Delete is refused', Refused('Delete', Fixed));
  AssertEquals('TBook is read-only: Save is refused', Refused('Save', Book('New', 0, 1)));
  AssertEquals(1, Int(Number('select count(*) from pb_books')));
  AssertEquals(1, Int(Number('select count(*) from pb_books where title = ''Fixed''')));
  GReadOnly := False;
  OrmMappingsChanged();
  { a Boolean as two texts: written, read, searched, counted }
  GTrueText := 'Y';
  OrmMappingsChanged();
  GFalseText := 'N';
  OrmMappingsChanged();
  NewUnitOfWork();
  AssertTrue(FAuthors.Save(Author('Calvino', 1923, 4.8)) > 0);
  Read := Author('Morante', 1912, 4.5);
  Read.Active := False;
  AssertTrue(FAuthors.Save(Read) > 0);
  AssertEquals(1, Int(Number('select count(*) from pb_authors where name = ''Calvino'' and note = ''Y''')));
  AssertEquals(1, Int(Number('select count(*) from pb_authors where name = ''Morante'' and note = ''N''')));
  Read := TAuthor.Create();
  AssertTrue(FAuthors.Get(1, Read));
  AssertTrue(Read.Active);
  AssertTrue(FAuthors.Get(2, Read));
  AssertFalse(Read.Active);
  Found := TList<TObject>.Create();
  FAuthors.FindFiltered(TOrmExample.Create(nil).WhereBoolean('Active', True), Found);
  AssertEquals('Calvino', Names(Found));
  Sample := TAuthor.Create();
  Sample.Active := True;
  Found := TList<TObject>.Create();
  FAuthors.FindFiltered(TOrmExample.Create(Sample), Found);
  AssertEquals('Calvino', Names(Found));
  Counts := TList<TOrmCount>.Create();
  FAuthors.CountBy(nil, 'Active', Counts);
  AssertEquals(2, Counts.Count);
  AssertEquals('0:1 1:1', IntToStr(Counts[0].Value.IntValue) + ':' + IntToStr(Counts[0].Count) + ' '
    + IntToStr(Counts[1].Value.IntValue) + ':' + IntToStr(Counts[1].Count));
  { the session writes the text too; a text that is neither reads as false }
  Read := TAuthor(FAuthors.Require(2));
  Read.Active := True;
  AssertEquals(1, FAuthors.Flush());
  AssertEquals(2, Int(Number('select count(*) from pb_authors where note = ''Y''')));
  Run('update pb_authors set note = ''maybe'' where id = 1');
  Read := TAuthor.Create();
  AssertTrue(FAuthors.Get(1, Read));
  AssertFalse(Read.Active);
  { two texts that cannot be told apart }
  GFalseText := 'Y';
  OrmMappingsChanged();
  NewUnitOfWork();
  Message := '';
  try
    FAuthors.Exists(1);
  except
    on E: Exception do
      Message := E.Message;
  end;
  AssertEquals('TAuthor: «Active» is stored as text: it must be a Boolean, with two different texts, neither empty', Message);
  GTrueText := '';
  OrmMappingsChanged();
  GFalseText := '';
  OrmMappingsChanged();
end;

{ Optimistic locking: the pages of a book play the version. }
procedure TPasbernateTests.Versions;
var
  Mine, Theirs: TBook;
  Message: string;
begin
  GVersion := 'Pages';
  OrmMappingsChanged();
  NewUnitOfWork();
  AssertTrue(FBooks.Save(Book('Il barone rampante', 0, 0)) > 0);
  AssertTrue(FBooks.Save(Book('Il visconte dimezzato', 0, 7)) > 0);
  { two readers of the same row; the first to write wins, and its object knows the new version }
  Mine := TBook.Create();
  Theirs := TBook.Create();
  AssertTrue(FBooks.Get(1, Mine));
  AssertTrue(FBooks.Get(1, Theirs));
  Theirs.Title := 'Theirs';
  AssertTrue(FBooks.Update(Theirs));
  AssertEquals(1, Int(Theirs.Pages));
  AssertEquals(1, Int(Number('select count(*) from pb_books where title = ''Theirs'' and pages = 1')));
  Mine.Title := 'Mine';
  AssertEquals('TBook: the row with id = 1 was written by someone else after it was read (it had version 0)',
    StaleOf(FBooks, Mine, False));
  AssertEquals(1, Int(Number('select count(*) from pb_books where title = ''Theirs'' and pages = 1')));
  { the winner writes again, even the same values (MySQL would count zero rows without a version) }
  AssertTrue(FBooks.Update(Theirs));
  AssertEquals(2, Int(Theirs.Pages));
  { a row that is not there is still "false", not "stale" }
  Mine.Id := 99;
  AssertFalse(FBooks.Update(Mine));
  { the session: Flush asks for the version, writes the next, and the object carries it }
  NewUnitOfWork();
  Mine := TBook(FBooks.Require(2));
  Mine.Title := 'Managed';
  AssertEquals(1, FBooks.Flush());
  AssertEquals(8, Int(Mine.Pages));
  AssertEquals(0, FBooks.Flush());
  AssertEquals(1, Int(Number('select count(*) from pb_books where title = ''Managed'' and pages = 8')));
  Run('update pb_books set pages = 20 where id = 2');
  Mine.Title := 'Too late';
  AssertEquals('TBook: the row with id = 2 was written by someone else after it was read (it had version 8)',
    StaleOf(FBooks, Mine, True));
  AssertEquals(1, Int(Number('select count(*) from pb_books where title = ''Managed''')));
  { a managed object: the version is the one the session read; a number written by hand in the
    object is ignored, as in Hibernate }
  NewUnitOfWork();
  Mine := TBook(FBooks.Require(2));
  Mine.Pages := 8;
  Mine.Title := 'Version by hand';
  AssertEquals(1, FBooks.Flush());
  AssertEquals(21, Int(Mine.Pages));
  AssertEquals(1, Int(Number('select count(*) from pb_books where title = ''Version by hand'' and pages = 21')));
  { a detached object carries its version: that is how a web form says what it had read }
  Theirs := TBook.Create();
  AssertTrue(FBooks.Get(2, Theirs));
  Theirs.Pages := 20;
  AssertTrue(StaleOf(FBooks, Theirs, False) <> '');
  { removing asks for the version too; a row already gone is not an error }
  Run('update pb_books set pages = 30 where id = 2');
  FBooks.Remove(Mine);
  AssertTrue(StaleOf(FBooks, Mine, True) <> '');
  AssertEquals(1, Int(Number('select count(*) from pb_books where id = 2')));
  NewUnitOfWork();
  Mine := TBook(FBooks.Require(2));
  FBooks.Remove(Mine);
  AssertEquals(1, FBooks.Flush());
  AssertEquals(0, Int(Number('select count(*) from pb_books where id = 2')));
  Mine := TBook(FBooks.Require(1));
  Run('delete from pb_books where id = 1');
  FBooks.Remove(Mine);
  AssertEquals(1, FBooks.Flush());
  { a version that cannot be one }
  GVersion := 'Title';
  OrmMappingsChanged();
  NewUnitOfWork();
  Message := '';
  try
    FBooks.Exists(1);
  except
    on E: Exception do
      Message := E.Message;
  end;
  AssertEquals('TBook: the version «Title» must be an integer column, not the key, never NULL', Message);
  GVersion := '';
  OrmMappingsChanged();
end;

procedure TPasbernateTests.OnServer(const Address: string);
begin
  if Address = '' then
    Exit;
  Open(Address);
  Crud();
  Open(Address);
  ByExample();
  Open(Address);
  Links();
  Open(Address);
  AcrossLinks();
  Open(Address);
  Session();
  Open(Address);
  Cascade();
  Open(Address);
  Versions();
  Open(Address);
  ReadOnlyAndTexts();
  Open(Address);
  ManyToMany();
  Open(Address);
  NeedLoadsTogether();
  Open(Address);
  QueryLanguage();
  Open(Address);
  QueryLists();
  Open(Address);
  QuerySyntax();
  Open(Address);
  QueryBooleans();
  Open(Address);
  QueryJoins();
  Open(Address);
  QueryObjects();
  Open(Address);
  QueryClasses();
  Open(Address);
  QueryRightJoins();
  Open(Address);
  QuerySameValues();
  Open(Address);
  QueryCase();
  Open(Address);
  QueryFunctions();
  Open(Address);
  QueryDates();
  Open(Address);
  QueryValues();
  Open(Address);
  BulkUpdate();
  Open(Address);
  BulkDelete();
  Open(Address);
  BulkRules();
  Open(Address);
  BulkSession();
  Open(Address);
  BulkFaults();
  Open(Address);
  JoinedLists();
  Open(Address);
  Subqueries();
  Open(Address);
  QuerySets();
  Open(Address);
  QuerySetObjects();
  Open(Address);
  QueryInside();
  Open(Address);
  QueryTuples();
  Open(Address);
  QueryThrough();
  Open(Address);
  ImplicitJoins();
  Open(Address);
  CriteriaJoins();
  Open(Address);
  QueryTogether();
  Open(Address);
  TheSession();
  Open(Address);
  SchemaFromTheClasses();
  Open(Address);
  Formulas();
  Open(Address);
  FixedFilter();
  Open(Address);
  TextKeys();
  Open(Address);
  TextKeyLinks();
  Run('drop table pb_countries');
  Run('drop table pb_cities');
  Run('drop table pb_twins');
  Run('drop table pb_books');
  Run('drop table pb_authors');
  Run('drop table pb_favourites');
end;

function TPasbernateTests.Country(const Code, Name, Zone: string): TCountry;
begin
  Result := TCountry.Create();
  Result.Code := Code;
  Result.Name := Name;
  Result.Zone := Zone;
end;

{ What a method refuses: 'fault: message'. What says which method: Get, GetByText, Save, Persist, Flush. }
function TPasbernateTests.KeyFault(Dao: TOrmDao; const What: string): string;
begin
  Result := '';
  try
    if What = 'Get' then
      Dao.Get(1, TCountry.Create())
    else if What = 'Find' then
      Dao.Find(1)
    else if What = 'Delete' then
      Dao.Delete(1)
    else if What = 'GetByText' then
      Dao.GetByText('IT', TAuthor.Create())
    else if What = 'RequireByText' then
      Dao.RequireByText('IT')
    else if What = 'Save' then
      Dao.Save(Country('', 'Nowhere', 'none'))
    else if What = 'Persist' then
      Dao.Persist(Country('', 'Nowhere', 'none'))
    else
      Dao.Flush();
  except
    on E: EOrmMapping do
      Result := E.Fault + ': ' + E.Message;
  end;
end;

{ A class whose key is a text given by the program: the same operations as with a number key. }
procedure TPasbernateTests.TextKeys;
var
  Read, Italy, Again, Spain: TCountry;
  Found: TList<TObject>;
  Names: TList<String>;
  Session: TOrmSession;
  Message: string;
begin
  { the row: the key is written as it is, and Save has no number to give }
  AssertEquals(0, Int(FCountries.Save(Country('IT', 'Italia', 'home'))));
  AssertEquals(0, Int(FCountries.Save(Country('FR', 'Francia', 'eu'))));
  AssertEquals(0, Int(FCountries.Save(Country('DE', 'Germania', 'eu'))));
  AssertEquals(1, Int(Number('select count(*) from pb_countries where code = ''IT'' and name = ''Italia''')));
  Read := TCountry.Create();
  AssertTrue(FCountries.GetByText('FR', Read));
  AssertEquals('Francia', Read.Name);
  AssertFalse(FCountries.GetByText('XX', Read));
  AssertTrue(FCountries.ExistsByText('DE'));
  AssertFalse(FCountries.ExistsByText('XX'));
  AssertEquals(3, Int(FCountries.Count()));
  { the key is never chosen by the database: an empty one is refused }
  AssertEquals('key-missing: TCountry: the key «Code» is a text and the program gives it: it is empty', KeyFault(FCountries, 'Save'));
  AssertEquals('key-missing: TCountry: the key «Code» is a text and the program gives it: it is empty', KeyFault(FCountries, 'Persist'));
  AssertEquals(3, Int(FCountries.Count()));
  { each kind of key has its methods }
  AssertEquals('key-is-text: TCountryDao.Get: the key of the class is a text: the method for it is GetByText', KeyFault(FCountries, 'Get'));
  AssertEquals('key-is-text: TCountryDao.Find: the key of the class is a text: the method for it is FindByText', KeyFault(FCountries, 'Find'));
  AssertEquals('key-is-text: TCountryDao.Delete: the key of the class is a text: the method for it is DeleteByText', KeyFault(FCountries, 'Delete'));
  AssertEquals('key-is-integer: TAuthorDao.GetByText: the key of the class is a number: the method for it has no «ByText»', KeyFault(FAuthors, 'GetByText'));
  AssertEquals('key-is-integer: TAuthorDao.RequireByText: the key of the class is a number: the method for it has no «ByText»',
    KeyFault(FAuthors, 'RequireByText'));
  { the same key twice; a row that is not there }
  Message := '';
  try
    FCountries.Save(Country('IT', 'Another', 'eu'));
  except
    on E: EOrmDuplicateKey do
      Message := 'duplicate';
  end;
  AssertEquals('duplicate', Message);
  Message := '';
  try
    FCountries.LoadByText('XX', Read);
  except
    on E: EOrmNotFound do
      Message := E.Message;
  end;
  AssertEquals('TCountry: no row with code = XX', Message);
  { update writes the other columns; all the rows come in key order }
  Read := Country('DE', 'Deutschland', 'eu');
  AssertTrue(FCountries.Update(Read));
  AssertFalse(FCountries.Update(Country('XX', 'Nowhere', 'none')));
  FCountries.SaveOrUpdate(Country('ES', 'Spagna', 'eu'));
  FCountries.SaveOrUpdate(Country('ES', 'España', 'eu'));
  Found := TList<TObject>.Create();
  FCountries.FindAll(Found);
  AssertEquals(4, Found.Count);
  AssertEquals('DE Deutschland', TCountry(Found[0]).Code + ' ' + TCountry(Found[0]).Name);
  AssertEquals('ES España', TCountry(Found[1]).Code + ' ' + TCountry(Found[1]).Name);
  AssertEquals('IT', TCountry(Found[3]).Code);
  { by example: a condition on a property, and an example that carries the key }
  Found := TList<TObject>.Create();
  FCountries.FindFiltered(TOrmExample.Create(nil).WhereText('Zone', ocEqual, 'eu'), Found);
  AssertEquals(3, Found.Count);
  Found := TList<TObject>.Create();
  FCountries.FindFiltered(TOrmExample.Create(Country('FR', '', '')), Found);
  AssertEquals(1, Found.Count);
  AssertEquals('Francia', TCountry(Found[0]).Name);
  AssertTrue(FCountries.DeleteByText('ES'));
  AssertFalse(FCountries.DeleteByText('ES'));
  { ---- the session: the same row is the same object ---- }
  NewUnitOfWork();
  Italy := TCountry(FCountries.FindByText('IT'));
  Again := TCountry(FCountries.FindByText('IT'));
  AssertTrue(Italy = Again);
  AssertTrue(FCountries.FindByText('XX') = nil);
  AssertTrue(FCountries.RequireByText('FR') <> nil);
  AssertEquals(2, OrmIdentityMapOf(FDatabase).Count());
  { Flush writes only the changed column, found by the text key }
  Run('update pb_countries set zone = ''behind'' where code = ''IT''');
  Italy.Name := 'Italy';
  AssertEquals('TCountry IT (Name)', OrmIdentityMapOf(FDatabase).Unwritten());
  AssertEquals(1, FCountries.Flush());
  AssertEquals(0, FCountries.Flush());
  AssertEquals(1, Int(Number('select count(*) from pb_countries where code = ''IT'' and name = ''Italy'' and zone = ''behind''')));
  AssertTrue(FCountries.Refresh(Italy));
  AssertEquals('behind', Italy.Zone);
  { a query gives the managed objects; the written language reads the key by its name or as "id" }
  Found := TList<TObject>.Create();
  FCountries.Query(TOrmExample.Create(nil).WhereText('Code', ocEqual, 'IT'), Found);
  AssertTrue(Found[0] = Italy);
  AssertTrue(FCountries.CreateQuery('from TCountry c where c.Code = :code').SetText('code', 'IT').First() = Italy);
  AssertTrue(FCountries.CreateQuery('from TCountry c where c.id = ''IT''').First() = Italy);
  AssertEquals(3, Int(FCountries.CreateQuery('select count(*) from TCountry').FirstRow().AsInteger(0)));
  { the door for every class }
  Session := TOrmSession.Create(FDatabase);
  AssertTrue(Session.GetByText('TCountry', 'IT') = Italy);
  AssertTrue(Session.GetByText('tcountry', 'XX') = nil);
  AssertTrue(Session.RequireByText('TCountry', 'FR') = FCountries.FindByText('FR'));
  { a new object: managed from here on; the key of a managed object does not change }
  Spain := Country('ES', 'Spagna', 'eu');
  AssertEquals(0, Int(Session.Persist(Spain)));
  AssertTrue(FCountries.Contains(Spain));
  AssertTrue(FCountries.FindByText('ES') = Spain);
  Message := '';
  try
    FCountries.Persist(Country('ES', 'Twice', 'eu'));
  except
    on E: EOrmMapping do
      Message := E.Fault + ': ' + E.Message;
  end;
  AssertEquals('persist-clash: TCountryDao.Persist: the session already manages another object for the row ES', Message);
  Spain.Code := 'PT';
  AssertEquals('key-changed: TCountry: the key of an object the session manages cannot change (it was ES)', KeyFault(FCountries, 'Flush'));
  Spain.Code := 'ES';
  { removed at the next Flush }
  FCountries.Remove(Spain);
  AssertEquals('TCountry ES (to remove)', OrmIdentityMapOf(FDatabase).Unwritten());
  AssertEquals(1, FCountries.Flush());
  AssertEquals(0, Int(Number('select count(*) from pb_countries where code = ''ES''')));
  { a managed row that someone else removed }
  Run('delete from pb_countries where code = ''FR''');
  TCountry(FCountries.FindByText('FR')).Name := 'gone';
  Message := '';
  try
    FCountries.Flush();
  except
    on E: EOrmNotFound do
      Message := E.Message;
  end;
  AssertEquals('TCountry: the row with code = FR is no longer there: what changed in the object cannot be written', Message);
  FCountries.Clear();
  { the schema: the key is a text column, and the table that is there has nothing missing }
  Names := TList<String>.Create();
  Names.Add('TCountry');
  AssertEquals('create table pb_countries (code text primary key, name text, zone text)', OrmSchemaScript(Names, odSqlite)[0]);
  AssertEquals('create table pb_countries (code text primary key, name text, zone text)', OrmSchemaScript(Names, odPostgres)[0]);
  AssertEquals(0, Pos('create table pb_countries (code varchar(190) primary key, name text, zone text)', OrmSchemaScript(Names, odMysql)[0]));
  AssertEquals(0, OrmSchemaGaps(FDatabase, Names).Count);
end;

function TPasbernateTests.City(const Name, CountryCode: string): TCity;
begin
  Result := TCity.Create();
  Result.Name := Name;
  Result.CountryCode := CountryCode;
end;

function TPasbernateTests.CityNames(Cities: TList<TCity>): string;
var
  Index: Int;
begin
  Result := '';
  for Index := 0 to Cities.Count - 1 do
  begin
    if Index > 0 then
      Result := Result + ', ';
    Result := Result + Cities[Index].Name;
  end;
end;

{ What the links of a city declared through that property are refused for. }
function TPasbernateTests.LinkFault(const By: string): string;
begin
  Result := '';
  GCityBy := By;
  OrmMappingsChanged();
  try
    OrmCheckLinks(OrmPlanOf(TCity.Create()));
  except
    on E: EOrmMapping do
      Result := E.Fault + ': ' + E.Message;
  end;
  GCityBy := 'CountryCode';
  OrmMappingsChanged();
end;

{ What the plan of a country is refused for when its mapping says What about converters. }
function TPasbernateTests.ConverterFault(const What: string): string;
begin
  Result := '';
  GWrongConverter := What;
  OrmMappingsChanged();
  try
    OrmPlanOf(TCountry.Create());
  except
    on E: EOrmMapping do
      Result := E.Fault + ': ' + E.Message;
  end;
  GWrongConverter := '';
  OrmMappingsChanged();
end;

procedure TPasbernateTests.ConvertersThatDoNotStand;
begin
  AssertEquals('enum-not: TCountry: the property «Name» is not of an enumerated type: EnumByName and EnumByNumber are for those',
    ConverterFault('enum'));
  AssertEquals('converter-not: TCountry: the converter of the property «Name» is not a TOrmConverter', ConverterFault('object'));
  AssertEquals(0, Pos('no-such-property: ', ConverterFault('missing')));
  AssertEquals('', ConverterFault(''));
end;

{ Links to and from a class whose key is a text: the linked object, the list, the table in the middle. }
procedure TPasbernateTests.TextKeyLinks;
var
  Italy, France: TCountry;
  Rome, Milan, Lyon, Nowhere: TCity;
  Found: TList<TObject>;
  Together: TList<TObject>;
  Names, Script: TList<String>;
  Rows: TList<TOrmRow>;
begin
  { the column of a link holds a key of the same kind as the key it points to }
  AssertEquals('link-kind: TCity.Country: the link «Id» and the key of the class TCountry are not of the same kind (number, text)', LinkFault('Id'));
  AssertEquals('', LinkFault('CountryCode'));
  FCountries.Save(Country('IT', 'Italia', 'home'));
  FCountries.Save(Country('FR', 'Francia', 'eu'));
  FCountries.Save(Country('SM', 'San Marino', 'eu'));
  AssertTrue(FCities.Save(City('Roma', 'IT')) > 0);
  AssertTrue(FCities.Save(City('Milano', 'IT')) > 0);
  AssertTrue(FCities.Save(City('Lione', 'FR')) > 0);
  AssertTrue(FCities.Save(City('Atlantide', '')) > 0);
  { an empty link is NULL in the table }
  AssertEquals(1, Int(Number('select count(*) from pb_cities where country_code is null')));
  { ---- detached objects: the linked object, and the list ---- }
  Rome := TCity.Create();
  AssertTrue(FCities.Get(1, Rome));
  AssertTrue(FCities.LoadReference(Rome, 'Country'));
  AssertEquals('Italia', Rome.Country.Name);
  Nowhere := TCity.Create();
  AssertTrue(FCities.Get(4, Nowhere));
  AssertFalse(FCities.LoadReference(Nowhere, 'Country'));
  Italy := TCountry.Create();
  AssertTrue(FCountries.GetByText('IT', Italy));
  FCountries.LoadChildren(Italy, 'Cities');
  AssertEquals('Milano, Roma', CityNames(Italy.Cities));
  { ---- the session ---- }
  NewUnitOfWork();
  { Need loads the link for all the objects of the same search with one read, and the same row is the same object }
  Found := TList<TObject>.Create();
  FCities.Query(TOrmExample.Create(nil).OrderBy('Id'), Found);
  AssertEquals(4, Found.Count);
  AssertEquals(4, FCities.Need(Found[0], 'Country'));
  Rome := TCity(Found[0]);
  Milan := TCity(Found[1]);
  Lyon := TCity(Found[2]);
  AssertEquals('Italia', Rome.Country.Name);
  AssertTrue(Rome.Country = Milan.Country);
  AssertEquals('Francia', Lyon.Country.Name);
  AssertTrue(TCity(Found[3]).Country = nil);
  AssertTrue(Rome.Country = FCountries.FindByText('IT'));
  { the list of a managed country: its managed cities }
  Italy := TCountry(FCountries.FindByText('IT'));
  AssertEquals(1, FCountries.Need(Italy, 'Cities'));
  AssertEquals('Milano, Roma', CityNames(Italy.Cities));
  AssertTrue(Italy.Cities[1] = Rome);
  { a fetched link: one read, with a join on the text key }
  NewUnitOfWork();
  Found := TList<TObject>.Create();
  FCities.Query(TOrmExample.Create(nil).Fetch('Country').WhereText('Country.Zone', ocEqual, 'home').OrderBy('Name'), Found);
  AssertEquals(2, Found.Count);
  AssertEquals('Milano Italia', TCity(Found[0]).Name + ' ' + TCity(Found[0]).Country.Name);
  AssertTrue(TCity(Found[0]).Country = TCity(Found[1]).Country);
  { the written language: through the link, the key of the linked object without a join, join fetch, a list }
  AssertEquals('Lione', TCity(FCities.CreateQuery('from TCity c where c.Country.Name = :name').SetText('name', 'Francia').First()).Name);
  AssertEquals(2, Int(FCities.CreateQuery('from TCity c where c.Country.id = :code').SetText('code', 'IT').Count()));
  AssertEquals(2, Int(FCities.CreateQuery('from TCity c where c.Country.Code = ''IT''').Count()));
  Together := TList<TObject>.Create();
  FCities.CreateQuery('from TCity c join fetch c.Country order by c.Name').List(Together);
  AssertEquals(3, Together.Count);
  AssertEquals('Lione Francia', TCity(Together[0]).Name + ' ' + TCity(Together[0]).Country.Name);
  AssertEquals('Italia', TCountry(FCountries.CreateQuery('select distinct n from TCountry n join n.Cities c where c.Name = ''Roma''').First()).Name);
  Rows := TList<TOrmRow>.Create();
  FCountries.CreateQuery('select n.Code, count(c) from TCountry n join n.Cities c group by n.Code order by n.Code').Rows(Rows);
  AssertEquals(2, Rows.Count);
  AssertEquals('FR 1', Rows[0].AsText(0) + ' ' + IntToStr(Rows[0].AsInteger(1)));
  AssertEquals('IT 2', Rows[1].AsText(0) + ' ' + IntToStr(Rows[1].AsInteger(1)));
  { ---- cascade: the cities of a country written with it ---- }
  GCityCascade := 'all';
  OrmMappingsChanged();
  NewUnitOfWork();
  { a new country with its cities: the text key goes into each city }
  France := Country('ES', 'Spagna', 'eu');
  France.Cities.Add(City('Madrid', ''));
  France.Cities.Add(City('Siviglia', ''));
  FCountries.Persist(France);
  AssertEquals(2, Int(Number('select count(*) from pb_cities where country_code = ''ES''')));
  AssertEquals('ES', France.Cities[0].CountryCode);
  { one more, one removed: an insert and a delete at the Flush }
  France.Cities.Add(City('Bilbao', ''));
  France.Cities.Delete(0);
  AssertEquals(2, FCountries.Flush());
  AssertEquals(1, Int(Number('select count(*) from pb_cities where name = ''Bilbao'' and country_code = ''ES''')));
  AssertEquals(0, Int(Number('select count(*) from pb_cities where name = ''Madrid''')));
  { the country removed: its cities go with it }
  FCountries.Remove(France);
  AssertTrue(FCountries.Flush() > 0);
  AssertEquals(0, Int(Number('select count(*) from pb_cities where country_code = ''ES''')));
  AssertEquals(0, Int(Number('select count(*) from pb_countries where code = ''ES''')));
  GCityCascade := '';
  OrmMappingsChanged();
  { a linked object with a text key written with its owner: it has its key before it has a row, so
    the table is asked; the second city finds the row there and only takes the code }
  GCountryCascade := True;
  OrmMappingsChanged();
  NewUnitOfWork();
  Nowhere := City('Lisbona', '');
  Nowhere.Country := Country('PT', 'Portogallo', 'eu');
  AssertTrue(FCities.Persist(Nowhere) > 0);
  AssertEquals('PT', Nowhere.CountryCode);
  { the code went into the city after its row was written: the Flush writes that column }
  AssertEquals(1, FCities.Flush());
  AssertEquals(1, Int(Number('select count(*) from pb_countries where code = ''PT'' and name = ''Portogallo''')));
  AssertTrue(FCountries.FindByText('PT') = Nowhere.Country);
  NewUnitOfWork();
  Nowhere := City('Porto', '');
  Nowhere.Country := Country('PT', 'Portogallo', 'eu');
  AssertTrue(FCities.Persist(Nowhere) > 0);
  AssertEquals(1, FCities.Flush());
  AssertEquals(2, Int(Number('select count(*) from pb_cities where country_code = ''PT''')));
  AssertEquals(1, Int(Number('select count(*) from pb_countries where code = ''PT''')));
  GCountryCascade := False;
  OrmMappingsChanged();
  { ---- many to many: the table in the middle holds the text key of the owner ---- }
  NewUnitOfWork();
  Italy := TCountry(FCountries.FindByText('IT'));
  AssertEquals(1, FCountries.Need(Italy, 'Twins'));
  AssertEquals(0, Italy.Twins.Count);
  Italy.Twins.Add(TCity(FCities.Find(3)));
  Italy.Twins.Add(TCity(FCities.Find(1)));
  AssertEquals(2, FCountries.Flush());
  AssertEquals(2, Int(Number('select count(*) from pb_twins where country_code = ''IT''')));
  NewUnitOfWork();
  Found := TList<TObject>.Create();
  FCountries.Query(TOrmExample.Create(nil).WhereText('Code', ocNotEqual, 'PT').OrderBy('Code'), Found);
  AssertEquals(3, FCountries.Need(Found[1], 'Twins'));
  AssertEquals('Lione, Roma', CityNames(TCountry(Found[1]).Twins));
  AssertEquals(0, TCountry(Found[0]).Twins.Count);
  TCountry(Found[1]).Twins.Delete(0);
  AssertEquals(1, FCountries.Flush());
  AssertEquals(1, Int(Number('select count(*) from pb_twins')));
  AssertEquals('Italia', TCountry(FCountries.CreateQuery('select distinct n from TCountry n join n.Twins t where t.Name = ''Roma''').First()).Name);
  FCountries.Remove(Found[1]);
  AssertTrue(FCountries.Flush() > 0);
  AssertEquals(0, Int(Number('select count(*) from pb_twins')));
  { ---- the schema: the columns that hold a text key ---- }
  Names := TList<String>.Create();
  Names.Add('TCountry');
  Names.Add('TCity');
  Script := OrmSchemaScript(Names, odSqlite);
  AssertEquals('create table pb_cities (id integer primary key, name text, country_code text)', Script[1]);
  AssertEquals('create table pb_twins (country_code text not null, city_id integer not null, primary key (country_code, city_id))', Script[2]);
  Script := OrmSchemaScript(Names, odMysql);
  AssertEquals('create table pb_cities (id bigint auto_increment primary key, name text, country_code varchar(190)) default charset=utf8mb4', Script[1]);
  AssertEquals(0, Pos('create table pb_twins (country_code varchar(190) not null, city_id bigint not null, primary key (country_code, city_id))', Script[2]));
  AssertEquals(0, OrmSchemaGaps(FDatabase, Names).Count);
end;

procedure TPasbernateTests.TextKeyLinksOnSqlite;
begin
  Open(FFolder + '/textkeylinks.sqlite');
  TextKeyLinks();
end;

procedure TPasbernateTests.TextKeysOnSqlite;
begin
  Open(FFolder + '/textkeys.sqlite');
  TextKeys();
end;

procedure TPasbernateTests.CrudOnSqlite;
begin
  Open(FFolder + '/crud.sqlite');
  Crud();
end;

procedure TPasbernateTests.ByExampleOnSqlite;
begin
  Open(FFolder + '/example.sqlite');
  ByExample();
end;

procedure TPasbernateTests.LinksOnSqlite;
begin
  Open(FFolder + '/links.sqlite');
  Links();
end;

procedure TPasbernateTests.AcrossLinksOnSqlite;
begin
  Open(FFolder + '/across.sqlite');
  AcrossLinks();
end;

procedure TPasbernateTests.SessionOnSqlite;
begin
  Open(FFolder + '/session.sqlite');
  Session();
end;

procedure TPasbernateTests.CascadeOnSqlite;
begin
  Open(FFolder + '/cascade.sqlite');
  Cascade();
end;

procedure TPasbernateTests.VersionsOnSqlite;
begin
  Open(FFolder + '/versions.sqlite');
  Versions();
end;

procedure TPasbernateTests.ReadOnlyAndTextsOnSqlite;
begin
  Open(FFolder + '/readonly.sqlite');
  ReadOnlyAndTexts();
end;

procedure TPasbernateTests.ManyToManyOnSqlite;
begin
  Open(FFolder + '/many.sqlite');
  ManyToMany();
end;

procedure TPasbernateTests.NeedOnSqlite;
begin
  Open(FFolder + '/need.sqlite');
  NeedLoadsTogether();
end;

function TPasbernateTests.FilterFault(const Text: string): string;
begin
  Result := '';
  GWhere := Text;
  OrmMappingsChanged();
  try
    try
      OrmPlanOf(TBook.Create());
    except
      on E: EOrmMapping do
        Result := E.Message;
    end;
  finally
    GWhere := '';
    OrmMappingsChanged();
  end;
end;

procedure TPasbernateTests.FixedFilterOnSqlite;
begin
  Open(FFolder + '/filter.sqlite');
  FixedFilter();
end;

{ The fixed filter of a class: the rows it leaves out do not exist for the class, however they are reached. }
procedure TPasbernateTests.FixedFilter;
var
  Found: TList<TObject>;
  Read: TBook;
  Calvino: TAuthor;
  Writers_: TList<TObject>;
begin
  SeedAuthors();
  FBooks.Save(Book('Il barone', 1, 10));
  FBooks.Save(Book('La storia', 2, 30));
  FBooks.Save(Book('Marcovaldo', 1, 20));
  FBooks.Save(Book('Un amore', 3, 5));
  FConnection.Exec('insert into pb_favourites (author_id, book_id) values (2, 1)');
  FConnection.Exec('insert into pb_favourites (author_id, book_id) values (2, 3)');
  GWhere := 'Pages >= :least and AuthorId > 0';
  OrmMappingsChanged();
  try
    NewUnitOfWork();
    FBooks.FormulaInteger('least', 20);
    Found := TList<TObject>.Create();
    { by key, all, counted }
    Read := TBook.Create();
    AssertFalse(FBooks.Get(1, Read));
    AssertTrue(FBooks.Get(2, Read));
    AssertFalse(FBooks.Exists(1));
    AssertTrue(FBooks.Find(4) = nil);
    FBooks.FindAll(Found);
    AssertEquals('La storia, Marcovaldo', Names(Found));
    AssertEquals(2, Int(FBooks.Count()));
    { searches and their counts }
    Found.Clear();
    FBooks.FindFiltered(TOrmExample.Create(nil).WhereInteger('AuthorId', ocEqual, 1), Found);
    AssertEquals('Marcovaldo', Names(Found));
    AssertEquals(2, Int(FBooks.CountFiltered(nil)));
    AssertEquals(50, Int(FBooks.SumOf(nil, 'Pages')));
    { the query language: the class of the query, a joined list, size and empty, a list through a table }
    Found.Clear();
    FBooks.CreateQuery('from TBook b order by b.Title').List(Found);
    AssertEquals('La storia, Marcovaldo', Names(Found));
    AssertEquals(1, Int(FBooks.CreateQuery('from TBook b where b.Author.Name = ''Calvino''').Count()));
    AssertEquals('Calvino, Morante', Writers(FAuthors.CreateQuery('select distinct a from TAuthor a join a.Books b order by a.Name')));
    AssertEquals('Buzzati, Calandra', Writers(FAuthors.CreateQuery('from TAuthor a where a.Books is empty order by a.Name')));
    AssertEquals('Calvino', Writers(FAuthors.CreateQuery('from TAuthor a where size(a.Books) = 1 and a.Name like ''Calv%''')));
    AssertEquals('Morante', Writers(FAuthors.CreateQuery('from TAuthor a where size(a.Favourites) = 1')));
    AssertEquals('Morante', Writers(FAuthors.CreateQuery('select distinct a from TAuthor a join a.Favourites f where f.Pages > 0')));
    { the lists of the linked objects: one to many and many to many }
    Calvino := TAuthor(FAuthors.CreateQuery('from TAuthor a join fetch a.Books where a.Name = ''Calvino''').First());
    AssertEquals(1, Calvino.Books.Count);
    AssertEquals('Marcovaldo', Calvino.Books[0].Title);
    Writers_ := TList<TObject>.Create();
    FAuthors.CreateQuery('from TAuthor a where a.Name = ''Morante''').List(Writers_);
    FAuthors.LoadChildren(Writers_[0], 'Favourites');
    AssertEquals(1, TAuthor(Writers_[0]).Favourites.Count);
    AssertEquals('Marcovaldo', TAuthor(Writers_[0]).Favourites[0].Title);
    { what is written is written: a row the class does not see can be saved, and updated }
    Read := Book('Racconto', 1, 3);
    AssertTrue(FBooks.Save(Read) > 0);
    Read.Pages := 4;
    AssertTrue(FBooks.Update(Read));
    AssertEquals(2, Int(FBooks.Count()));
    FBooks.FormulaInteger('least', 1);
    AssertEquals(5, Int(FBooks.Count()));
  finally
    GWhere := '';
    OrmMappingsChanged();
  end;
  { without the filter, as before }
  NewUnitOfWork();
  AssertEquals(5, Int(FBooks.Count()));
  { read and checked with the mapping: what does not hold is said there, with the text and the column }
  AssertEquals('TBook: the fixed filter «from TBook where Pagine > 1»: query, column 18: the class TBook has no property «Pagine»', FilterFault('Pagine > 1'));
  AssertEquals('TBook: the fixed filter «from TBook where Title = ''x''»: in a fixed filter a value is a whole number, true or false: anything else is a parameter (:name), given once for the unit of work',
    FilterFault('Title = ''x'''));
  AssertEquals('TBook: the fixed filter «from TBook where Author.Name = :name»: a fixed filter looks only at the properties of its own class, not through a link',
    FilterFault('Author.Name = :name'));
  AssertEquals('TBook: the fixed filter «from TBook where Pages >»: query, column 25: expected a value (a property, a number, a text, a parameter), found the end of the query',
    FilterFault('Pages >'));
  AssertEquals('', FilterFault('Title = :title and (Pages between 1 and 10 or AuthorId is null)'));
end;

procedure TPasbernateTests.FormulasOnSqlite;
begin
  Open(FFolder + '/formulas.sqlite');
  Formulas();
end;

{ A computed property: read with every row, usable in conditions and orders, never written. }
procedure TPasbernateTests.Formulas;
var
  Found: TList<TObject>;
  Read, Managed: TBook;
  Message: string;
  Names: TList<String>;
  Calvino: TAuthor;
begin
  SeedAuthors();
  FBooks.Save(Book('Il barone', 1, 10));
  FBooks.Save(Book('La storia', 2, 30));
  FBooks.Save(Book('Marcovaldo', 1, 20));
  GFormula := 'case when {alias}.pages >= :thick then {alias}.pages * 2 else {alias}.pages end';
  OrmMappingsChanged();
  try
    NewUnitOfWork();
    AssertEquals('id, title, author_id, pages, weight', OrmPlanOf(TBook.Create()).ColumnList());
    { the parameter has no value yet: said with its name, before the database is asked }
    Message := '';
    Found := TList<TObject>.Create();
    try
      FBooks.FindAll(Found);
    except
      on E: EOrmMapping do
        Message := E.Fault + '|' + E.Message;
    end;
    AssertEquals('formula-param|formula: the parameter «thick» has no value (it is given once for the unit of work: FormulaInteger, FormulaText, FormulaDate)', Message);
    { given once to one DAO, it holds for the others of the same unit of work }
    FAuthors.FormulaInteger('thick', 20);
    FBooks.FindAll(Found);
    AssertEquals(3, Found.Count);
    AssertEquals('10 60 40', IntToStr(TBook(Found[0]).Weight) + ' ' + IntToStr(TBook(Found[1]).Weight) + ' ' + IntToStr(TBook(Found[2]).Weight));
    Read := TBook.Create();
    AssertTrue(FBooks.Get(2, Read));
    AssertEquals(60, Int(Read.Weight));
    { in the criteria and in the order of a search }
    Found.Clear();
    FBooks.FindSorted(TOrmExample.Create(nil).WhereInteger('Weight', ocGreater, 30), 'Weight', True, 0, 10, Found);
    AssertEquals('La storia, Marcovaldo', Self.Names(Found));
    AssertEquals(100, Int(FBooks.SumOf(TOrmExample.Create(nil).WhereInteger('Weight', ocGreater, 30), 'Weight')));
    { in the query language: conditions, order, values, through a join, more than once in a statement }
    Found.Clear();
    FBooks.CreateQuery('from TBook b where b.Weight > 15 and b.Weight < 50 order by b.Weight desc').List(Found);
    AssertEquals('Marcovaldo', Self.Names(Found));
    AssertEquals(110, Int(FBooks.CreateQuery('select sum(b.Weight) from TBook b').FirstRow().AsInteger(0)));
    AssertEquals('Morante', Writers(FAuthors.CreateQuery('select distinct a from TAuthor a join a.Books b where b.Weight = 60')));
    Found.Clear();
    FBooks.CreateQuery('from TBook b join fetch b.Author where b.Author.Name = ''Calvino'' order by b.Weight').List(Found);
    AssertEquals('Il barone, Marcovaldo', Self.Names(Found));
    AssertEquals('Calvino 40', TBook(Found[1]).Author.Name + ' ' + IntToStr(TBook(Found[1]).Weight));
    { in the lists of the linked objects, however they are loaded }
    Calvino := TAuthor(FAuthors.CreateQuery('from TAuthor a join fetch a.Books where a.Name = ''Calvino''').First());
    AssertEquals('10 40', IntToStr(Calvino.Books[0].Weight) + ' ' + IntToStr(Calvino.Books[1].Weight));
    { the value changes with the parameter }
    FBooks.FormulaInteger('thick', 10);
    AssertTrue(FBooks.Get(1, Read));
    AssertEquals(20, Int(Read.Weight));
    FBooks.FormulaInteger('thick', 20);
    { never written: a number put in the object is ignored by Update, Save and the session }
    Read.Weight := 999;
    Read.Pages := 11;
    AssertTrue(FBooks.Update(Read));
    Read := Book('Palomar', 1, 25);
    Read.Weight := 7;
    AssertEquals(4, Int(FBooks.Save(Read)));
    NewUnitOfWork();
    FBooks.FormulaInteger('thick', 20);
    Managed := TBook(FBooks.Find(1));
    AssertEquals(11, Int(Managed.Weight));
    Managed.Weight := 500;
    AssertEquals(0, FBooks.Flush());
    AssertEquals(50, Int(TBook(FBooks.Find(4)).Weight));
    { the schema: what is computed is not a column, and nothing is missing }
    Names := TList<String>.Create();
    Names.Add('TBook');
    AssertEquals(0, Pos('create table pb_books (id ', OrmSchemaScript(Names, odSqlite)[0]));
    AssertTrue(Pos('weight', OrmSchemaScript(Names, odSqlite)[0]) < 0);
    AssertEquals(0, OrmSchemaGaps(FDatabase, Names).Count);
    { a formula cannot be what a link goes through }
    GFormula := '';
    OrmMappingsChanged();
  finally
    GFormula := '';
    OrmMappingsChanged();
  end;
end;

procedure TPasbernateTests.SchemaFromTheClassesOnSqlite;
var
  Names: TList<String>;
  Script: TList<String>;
  Message: string;
begin
  Open(FFolder + '/schema.sqlite');
  SchemaFromTheClasses();
  { the statements, word for word }
  Names := TList<String>.Create();
  Names.Add('TAuthor');
  Names.Add('tbook');
  Script := OrmSchemaScript(Names, odSqlite);
  AssertEquals(5, Script.Count);
  AssertEquals('create table pb_authors (id integer primary key, name text, note text, born text, active integer, rating real)', Script[0]);
  AssertEquals('create table pb_books (id integer primary key, title text, author_id integer, pages integer)', Script[1]);
  AssertEquals('create table pb_favourites (author_id integer not null, book_id integer not null, primary key (author_id, book_id))', Script[2]);
  AssertEquals('create index ix_pb_books_author_id on pb_books (author_id)', Script[3]);
  AssertEquals('create index ix_pb_favourites_book_id on pb_favourites (book_id)', Script[4]);
  Script := OrmSchemaScript(Names, odPostgres);
  AssertEquals('create table pb_authors (id bigserial primary key, name text, note text, born date, active integer, rating double precision)',
    Script[0]);
  Script := OrmSchemaScript(Names, odMysql);
  AssertEquals('create table pb_books (id bigint auto_increment primary key, title text, author_id bigint, pages bigint) default charset=utf8mb4',
    Script[1]);
  Names.Add('TNobody');
  Message := '';
  try
    OrmSchemaScript(Names, odSqlite);
  except
    on E: EOrmMapping do
      Message := E.Message;
  end;
  AssertEquals('schema: «TNobody» is not a mapped class (nobody describes it, or it declares no table)', Message);
end;

{ The tables made from the classes, on a database that has none: then the usual work on them. }
procedure TPasbernateTests.SchemaFromTheClasses;
var
  Names: TList<String>;
  Script: TList<String>;
  Index: Int;
  Session: TOrmSession;
  Calvino: TAuthor;
  Gaps: TList<TOrmSchemaGap>;
  Draft: TList<String>;
begin
  Run('drop table pb_favourites');
  Run('drop table pb_books');
  Run('drop table pb_authors');
  Names := TList<String>.Create();
  Names.Add('TAuthor');
  Names.Add('TBook');
  Script := OrmSchemaScript(Names, FDatabase.Dialect('main'));
  for Index := 0 to Script.Count - 1 do
    Run(Script[Index]);
  NewUnitOfWork();
  SeedAuthors();
  AssertTrue(FBooks.Save(Book('Il barone', 1, 10)) > 0);
  AssertTrue(FBooks.Save(Book('La storia', 2, 30)) > 0);
  NewUnitOfWork();
  Session := TOrmSession.Create(FDatabase);
  Calvino := TAuthor(Session.CreateQuery('from TAuthor a join fetch a.Books where a.Name = :name').SetText('name', 'Calvino').First());
  AssertEquals('Il barone', Calvino.Books[0].Title);
  AssertEquals(1923, Calvino.Born.Year);
  AssertTrue(Calvino.Active);
  AssertTrue(Abs(Calvino.Rating - 4.5) < 0.001);
  { the table in the middle: a favourite written by the session, read back }
  FAuthors.LoadChildren(Calvino, 'Favourites');
  Calvino.Favourites.Add(TBook(Session.Get('TBook', 2)));
  Session.Flush();
  NewUnitOfWork();
  AssertEquals('Calvino', Writers(FAuthors.CreateQuery('select distinct a from TAuthor a join a.Favourites f where f.Title = ''La storia''')));
  AssertEquals(2, Int(FAuthors.CreateQuery('from TAuthor a where a.Born is null or a.Note is null').Count() - 2));
  { the classes against the database: nothing is missing }
  NewUnitOfWork();
  AssertEquals(0, OrmSchemaGaps(FDatabase, Names).Count);
  { a table gone, the table in the middle gone, a table with two columns less: said all together }
  Run('drop table pb_favourites');
  Run('drop table pb_books');
  Run('drop table pb_authors');
  Run(Copy(Script[1], 0, Pos(', author_id', Script[1])) + ')');
  Gaps := OrmSchemaGaps(FDatabase, Names);
  AssertEquals(3, Gaps.Count);
  AssertEquals('TAuthor: the database «main» has no table pb_authors', Gaps[0].Text());
  AssertTrue(Gaps[0].Detail <> '');
  AssertEquals('TAuthor.Favourites: the database «main» has no table pb_favourites (the table in the middle of the link)', Gaps[1].Text());
  AssertEquals('TBook: the table pb_books of the database «main» has no columns author_id, pages', Gaps[2].Text());
  { the draft of what is missing: run as it is, it brings the database to the classes }
  Draft := OrmSchemaDraft(FDatabase, Names);
  AssertEquals(6, Draft.Count);
  AssertEquals(Script[0], Draft[0]);
  AssertEquals(Script[2], Draft[1]);
  AssertEquals(0, Pos('alter table pb_books add column author_id ', Draft[2]));
  AssertEquals(0, Pos('alter table pb_books add column pages ', Draft[3]));
  AssertEquals('create index ix_pb_favourites_book_id on pb_favourites (book_id)', Draft[4]);
  AssertEquals('create index ix_pb_books_author_id on pb_books (author_id)', Draft[5]);
  for Index := 0 to Draft.Count - 1 do
    Run(Draft[Index]);
  NewUnitOfWork();
  AssertEquals(0, OrmSchemaGaps(FDatabase, Names).Count);
  AssertEquals(0, OrmSchemaDraft(FDatabase, Names).Count);
  AssertTrue(FBooks.Save(Book('Menzogna e sortilegio', 2, 700)) > 0);
end;

procedure TPasbernateTests.TheSessionOnSqlite;
begin
  Open(FFolder + '/session.sqlite');
  TheSession();
end;

{ The session as the one door: queries on any class, objects by key, writes. }
procedure TPasbernateTests.TheSession;
var
  Session: TOrmSession;
  Calvino: TAuthor;
  Written: TBook;
  Message: string;
begin
  SeedAuthors();
  AssertTrue(FBooks.Save(Book('Il barone', 1, 10)) > 0);
  AssertTrue(FBooks.Save(Book('Il visconte', 1, 20)) > 0);
  AssertTrue(FBooks.Save(Book('La storia', 2, 30)) > 0);
  AssertTrue(FBooks.Save(Book('Anonimo', 0, 5)) > 0);
  NewUnitOfWork();
  Session := TOrmSession.Create(FDatabase);
  { a query on any class, from the same door: the class is the one after "from" }
  AssertEquals('Il barone, Il visconte', Shelf(Session.CreateQuery('from TBook b where b.Author.Name = :name order by b.Title')
    .SetText('name', 'Calvino')));
  AssertEquals('Buzzati', Writers(Session.CreateQuery('from tauthor a where a.id = 3')));
  AssertEquals(4, Int(Session.CreateQuery('select count(*) from TBook').FirstRow().AsInteger(0)));
  AssertEquals('Il visconte, La storia', Shelf(Session.NamedQuery('TBook', 'longerThan').SetInteger('pages', 15)));
  { the same row is the same object, whoever reads it: the session, a query, a DAO }
  Calvino := TAuthor(Session.Get('TAuthor', 1));
  AssertTrue(Calvino = FAuthors.Find(1));
  AssertTrue(TBook(Session.CreateQuery('from TBook b join fetch b.Author where b.Pages = 10').First()).Author = Calvino);
  AssertTrue(Session.Get('tbook', 999) = nil);
  AssertTrue(Session.Contains(Calvino));
  AssertEquals(2, Session.Need(Calvino, 'Books') * Calvino.Books.Count);
  { what changes is written by Flush, only the changed columns }
  Calvino.Rating := 5.0;
  AssertEquals('TAuthor 1 (Rating)', Session.Unwritten());
  AssertEquals(1, Session.Flush());
  AssertEquals('', Session.Unwritten());
  { a new object becomes a row, a removed one goes at the Flush }
  Written := Book('Marcovaldo', 1, 40);
  AssertTrue(Session.Persist(Written) > 0);
  AssertTrue(Session.Contains(Written));
  AssertEquals(3, Int(Session.CreateQuery('from TBook b where b.Author.id = 1').Count()));
  Session.Remove(Written);
  Session.Flush();
  AssertEquals(2, Int(Session.CreateQuery('from TBook b where b.Author.id = 1').Count()));
  Session.Clear();
  AssertEquals(0, Session.Count());
  AssertTrue(Abs(TAuthor(Session.Require('TAuthor', 1)).Rating - 5.0) < 0.001);
  { what is not there }
  Message := '';
  try
    Session.CreateQuery('from TNobody n where n.Name = 1');
  except
    on E: EOrmMapping do
      Message := E.Fault + ': ' + E.Message;
  end;
  AssertEquals('hql-unknown-class: query, column 6: there is no class «TNobody»', Message);
  try
    Session.Get('TNobody', 1);
  except
    on E: EOrmMapping do
      Message := E.Message;
  end;
  AssertEquals('the session knows no class «TNobody»: nobody describes it', Message);
  try
    Session.Persist(nil);
  except
    on E: EOrmMapping do
      Message := E.Fault;
  end;
  AssertEquals('no-entity', Message);
end;

procedure TPasbernateTests.QueryValuesOnSqlite;
begin
  Open(FFolder + '/values.sqlite');
  QueryValues();
end;

{ The rows of a query of values: the values of each row joined by a colon, a bar after each row. }
function TPasbernateTests.Table(Query: TOrmHql): string;
var
  Found: TList<TOrmRow>;
  Index, Inner: Int;
begin
  Found := TList<TOrmRow>.Create();
  Query.Rows(Found);
  Result := '';
  for Index := 0 to Found.Count - 1 do
  begin
    for Inner := 0 to Found[Index].Count() - 1 do
    begin
      if Inner > 0 then
        Result := Result + ':';
      if Found[Index].IsNull(Inner) then
        Result := Result + 'null'
      else
        Result := Result + Found[Index].AsText(Inner);
    end;
    Result := Result + '|';
  end;
end;

{ The query language: values instead of objects, count and the like, groups. }
procedure TPasbernateTests.QueryValues;
var
  Row: TOrmRow;
  Found: TList<TObject>;
  Rows: TList<TOrmRow>;
  Message: string;
begin
  SeedAuthors();
  AssertTrue(FBooks.Save(Book('Il barone', 1, 10)) > 0);
  AssertTrue(FBooks.Save(Book('Il visconte', 1, 20)) > 0);
  AssertTrue(FBooks.Save(Book('La storia', 2, 30)) > 0);
  AssertTrue(FBooks.Save(Book('Anonimo', 0, 5)) > 0);
  NewUnitOfWork();
  { properties and expressions; a name given with "as" orders the rows and finds the value }
  AssertEquals('La storia:60|Il visconte:40|Il barone:20|', Table(FBooks.CreateQuery(
    'select b.Title, b.Pages * 2 as twice from TBook b where b.Pages >= 10 order by twice desc')));
  Row := FBooks.CreateQuery('select b.Title, b.Pages * 2 as twice from TBook b where b.Pages >= 10 order by twice desc').FirstRow();
  AssertEquals(60, Int(Row.AsInteger(Row.IndexOf('Twice'))));
  AssertEquals('Il visconte:40|Il barone:20|', Table(FBooks.CreateQuery(
    'select b.Title, b.Pages * 2 as twice from TBook b order by twice desc').SetFirst(1).SetMax(2)));
  AssertEquals('Il barone:Calvino|', Table(FBooks.CreateQuery(
    'select b.Title, b.Author.Name from TBook b where b.Pages <= 10 order by b.Pages desc')));
  AssertEquals('Il barone:Calvino|Anonimo:null|', Table(FBooks.CreateQuery(
    'select b.Title, a.Name from TBook b left join b.Author a where b.Pages <= 10 order by b.Pages desc')));
  { count, sum, min, max, avg over all the rows }
  AssertEquals(4, Int(FBooks.CreateQuery('select count(*) from TBook').FirstRow().AsInteger(0)));
  Row := FBooks.CreateQuery('select count(b), sum(b.Pages), min(b.Pages), max(b.Pages), avg(b.Pages) from TBook b where b.Pages > :none')
    .SetInteger('none', 0).FirstRow();
  AssertEquals('4 65 5 30', IntToStr(Row.AsInteger(0)) + ' ' + IntToStr(Row.AsInteger(1)) + ' ' + IntToStr(Row.AsInteger(2)) + ' '
    + IntToStr(Row.AsInteger(3)));
  AssertTrue(Abs(Row.AsFloat(4) - 16.25) < 0.001);
  Row := FAuthors.CreateQuery('select min(a.Name), max(a.Born), max(a.Rating), count(a.Born), count(distinct a.Active) from TAuthor a').FirstRow();
  AssertEquals('Buzzati 1923-03-09 3 1', Row.AsText(0) + ' ' + Row.AsText(1) + ' ' + Row.AsText(3) + ' ' + Row.AsText(4));
  AssertTrue(Abs(Row.AsFloat(2) - 4.8) < 0.001);
  Row := FAuthors.CreateQuery('select a.Name, a.Active, a.Rating from TAuthor a where a.id = 1').FirstRow();
  AssertTrue(Row.AsBoolean(1));
  AssertEquals(4, Int(Row.AsInteger(2)));
  { groups: authors with how many books and the longest; who has none has no longest }
  AssertEquals('Buzzati:0:null|Calandra:0:null|Calvino:2:20|Morante:1:30|', Table(FAuthors.CreateQuery(
    'select a.Name, count(b), max(b.Pages) as longest from TAuthor a left join a.Books b group by a.Name order by a.Name')));
  AssertEquals('Calvino:30|Morante:30|', Table(FAuthors.CreateQuery(
    'select a.Name, sum(b.Pages) as pages from TAuthor a join a.Books b group by a.Name having sum(b.Pages) >= :least order by pages desc, a.Name')
    .SetInteger('least', 30)));
  AssertEquals('Morante:1|Calvino:2|', Table(FAuthors.CreateQuery(
    'select a.Name, count(b) from TAuthor a join a.Books b group by a.Name order by count(b), a.Name')));
  { distinct values }
  AssertEquals('0|1|2|', Table(FBooks.CreateQuery('select distinct b.AuthorId from TBook b order by b.AuthorId')));
  AssertEquals('3|', Table(FBooks.CreateQuery('select count(distinct b.AuthorId) from TBook b')));
  { objects, grouped: who has more than one book }
  AssertEquals('Calvino', Writers(FAuthors.CreateQuery(
    'select a from TAuthor a join a.Books b group by a.id, a.Name, a.Note, a.Born, a.Active, a.Rating having count(b) > 1')));
  { no row at all }
  AssertTrue(FBooks.CreateQuery('select b.Title from TBook b where b.Pages > 1000').FirstRow() = nil);
  { what is refused }
  AssertEquals('hql-aggregate-where', FaultCode(FBooks, 'from TBook b where count(b) > 1'));
  AssertEquals('hql-type', FaultCode(FBooks, 'select sum(b.Title) from TBook b'));
  AssertEquals('hql-syntax', FaultCode(FBooks, 'select sum(*) from TBook b'));
  Found := TList<TObject>.Create();
  Rows := TList<TOrmRow>.Create();
  Message := '';
  try
    FBooks.CreateQuery('select b.Title from TBook b').List(Found);
  except
    on E: EOrmMapping do
      Message := E.Fault;
  end;
  AssertEquals('hql-not-entities', Message);
  try
    FBooks.CreateQuery('select b from TBook b').Rows(Rows);
  except
    on E: EOrmMapping do
      Message := E.Fault;
  end;
  AssertEquals('hql-not-values', Message);
  try
    FBooks.CreateQuery('select count(*) from TBook b').Count();
  except
    on E: EOrmMapping do
      Message := E.Fault;
  end;
  AssertEquals('hql-count-grouped', Message);
  try
    FBooks.CreateQuery('select b.Title from TBook b').FirstRow().IndexOf('pages');
  except
    on E: EOrmMapping do
      Message := E.Message;
  end;
  AssertEquals('the row has no value named «pages»', Message);
end;

procedure TPasbernateTests.QueryListsOnSqlite;
begin
  Open(FFolder + '/lists.sqlite');
  QueryLists();
end;

procedure TPasbernateTests.QuerySyntaxOnSqlite;
begin
  Open(FFolder + '/syntax.sqlite');
  QuerySyntax();
end;

procedure TPasbernateTests.QueryBooleansOnSqlite;
begin
  Open(FFolder + '/booleans.sqlite');
  QueryBooleans();
end;

function TPasbernateTests.Ints(const Values: array of Int): TList<Int>;
var
  Index: Int;
begin
  Result := TList<Int>.Create();
  for Index := 0 to High(Values) do
    Result.Add(Values[Index]);
end;

function TPasbernateTests.Texts(const Values: array of string): TList<String>;
var
  Index: Int;
begin
  Result := TList<String>.Create();
  for Index := 0 to High(Values) do
    Result.Add(Values[Index]);
end;

{ The message of a query that is refused only when it is run. }
function TPasbernateTests.RunFault(Query: TOrmHql): string;
var
  Found: TList<TObject>;
begin
  Result := '';
  Found := TList<TObject>.Create();
  try
    Query.List(Found);
  except
    on E: EOrmMapping do
      Result := E.Fault + ': ' + E.Message;
  end;
end;

{ The query language: a list as a parameter, and NULL. }
procedure TPasbernateTests.QueryLists;
var
  Query: TOrmHql;
  Given, Nothing: TList<Int>;
  Index: Int;
  Message: string;
begin
  SeedAuthors();
  AssertTrue(FBooks.Save(Book('Il barone', 1, 10)) > 0);
  AssertTrue(FBooks.Save(Book('Il visconte', 1, 20)) > 0);
  AssertTrue(FBooks.Save(Book('La storia', 2, 30)) > 0);
  AssertTrue(FBooks.Save(Book('Anonimo', 0, 5)) > 0);
  NewUnitOfWork();
  { with the parentheses and without; not in }
  AssertEquals('Il barone, La storia', Shelf(FBooks.CreateQuery('from TBook b where b.id in :ids').SetIntegers('ids', Ints([1, 3]))));
  AssertEquals('Il barone, La storia', Shelf(FBooks.CreateQuery('from TBook b where b.id in (:IDS)').SetIntegers('ids', Ints([3, 1, 3]))));
  AssertEquals('Il visconte, Anonimo', Shelf(FBooks.CreateQuery('from TBook b where b.id not in :ids').SetIntegers('ids', Ints([1, 3]))));
  AssertEquals('La storia, Anonimo', Shelf(FBooks.CreateQuery('from TBook b where b.Title in :titles')
    .SetTexts('titles', Texts(['Anonimo', 'La storia', 'L''altro, ''']))));
  AssertEquals('La storia', Shelf(FBooks.CreateQuery('from TBook b where b.Author.Name not in (:names)').SetTexts('names', Texts(['Calvino']))));
  { one value; a list among single values; two lists; the same list twice; a list against a number with decimals }
  AssertEquals('La storia', Shelf(FBooks.CreateQuery('from TBook b where b.id in :ids').SetIntegers('ids', Ints([3]))));
  AssertEquals('Il visconte', Shelf(FBooks.CreateQuery('from TBook b where b.id in :one').SetInteger('one', 2)));
  AssertEquals('Il barone, Il visconte, Anonimo', Shelf(FBooks.CreateQuery('from TBook b where b.id in (1, :ids, :one)')
    .SetIntegers('ids', Ints([4])).SetInteger('one', 2)));
  AssertEquals('Il visconte, La storia', Shelf(FBooks.CreateQuery('from TBook b where b.Pages > 10 and (b.id in :ids or b.Author.id in :ids)')
    .SetIntegers('ids', Ints([2]))));
  AssertEquals(0, Int(FAuthors.CreateQuery('from TAuthor a where a.Rating in :ratings').SetIntegers('ratings', Ints([4, 5])).Count()));
  { an object by its key; a value written at the left }
  AssertEquals('Il barone, Il visconte', Shelf(FBooks.CreateQuery('from TBook b where b.Author in :who').SetIntegers('who', Ints([1, 3]))));
  AssertEquals(4, Int(FBooks.CreateQuery('from TBook b where 7 in :ids').SetIntegers('ids', Ints([7, 8])).Count()));
  AssertEquals(4, Int(FBooks.CreateQuery('from TBook b where :one in (1, 2)').SetInteger('one', 2).Count()));
  { in a subquery and in a having }
  AssertEquals('Morante', Writers(FAuthors.CreateQuery(
    'from TAuthor a where a.id in (select b.Author.id from TBook b where b.Pages in :pages)').SetIntegers('pages', Ints([30, 31]))));
  AssertEquals('Calvino:2|', Table(FAuthors.CreateQuery(
    'select a.Name, count(b) from TAuthor a join a.Books b group by a.Name having count(b) in :counts').SetIntegers('counts', Ints([2, 3]))));
  { nothing is in an empty list, and everything is out of it; the book with no author is lost by the path }
  Nothing := TList<Int>.Create();
  AssertEquals('', Shelf(FBooks.CreateQuery('from TBook b where b.id in :ids').SetIntegers('ids', Nothing)));
  AssertEquals(0, Int(FBooks.CreateQuery('from TBook b where b.id in (:ids)').SetIntegers('ids', Nothing).Count()));
  AssertEquals(4, Int(FBooks.CreateQuery('from TBook b left join b.Author a where a.Name not in :names').SetTexts('names', TList<String>.Create()).Count()));
  AssertEquals(3, Int(FBooks.CreateQuery('from TBook b where b.Author.Name not in :names').SetTexts('names', TList<String>.Create()).Count()));
  AssertEquals(4, Int(FBooks.CreateQuery('from TBook b where not (b.id in :ids)').SetIntegers('ids', Nothing).Count()));
  AssertEquals('Il barone', Shelf(FBooks.CreateQuery('from TBook b where b.Pages + 1 in :ids or b.Pages = :pages')
    .SetIntegers('ids', Nothing).SetInteger('pages', 10)));
  AssertEquals(0, Int(FBooks.CreateQuery('from TBook b where b.id in ()').Count()));
  AssertEquals(4, Int(FBooks.CreateQuery('from TBook b where b.id not in ()').Count()));
  { the same query with lists of different lengths: the tree is not written; the list given is copied }
  Query := FBooks.CreateQuery('from TBook b where b.id in :ids');
  Given := Ints([1]);
  Query.SetIntegers('ids', Given);
  Given.Add(2);
  AssertEquals('Il barone', Shelf(Query));
  AssertEquals('Il barone, Il visconte', Shelf(Query.SetIntegers('ids', Given)));
  AssertEquals('Anonimo', Shelf(Query.SetInteger('ids', 4)));
  AssertEquals('La storia', Shelf(FBooks.CreateQuery('from TBook b where b.id in :ids').SetIntegers('ids', Ints([3]))));
  { a long one }
  Given := TList<Int>.Create();
  for Index := 2 to 600 do
    Given.Add(Index);
  AssertEquals('Il visconte, La storia, Anonimo', Shelf(Query.SetIntegers('ids', Given)));
  AssertEquals('Il barone', Shelf(FBooks.CreateQuery('from TBook b where b.id not in :ids').SetIntegers('ids', Given)));
  { NULL: no comparison is true, and «is null» says it is; the same query with a value }
  Query := FBooks.CreateQuery('from TBook b where (:name is null or b.Author.Name = :name) and b.Pages >= 10');
  AssertEquals('Il barone, Il visconte, La storia', Shelf(Query.SetNull('name')));
  AssertEquals('La storia', Shelf(Query.SetText('name', 'Morante')));
  AssertEquals(0, Int(FBooks.CreateQuery('from TBook b where b.Pages = :pages').SetNull('pages').Count()));
  AssertEquals(0, Int(FBooks.CreateQuery('from TBook b where not (b.Pages = :pages)').SetNull('pages').Count()));
  AssertEquals(0, Int(FBooks.CreateQuery('from TBook b where b.Pages not in (1, :pages)').SetNull('pages').Count()));
  AssertEquals(1, Int(FBooks.CreateQuery('from TBook b where b.id in :ids or b.id = 1').SetNull('ids').Count()));
  AssertEquals(0, Int(FAuthors.CreateQuery('from TAuthor a where a.Born > :day or :flag or a.Name like :name')
    .SetNull('day').SetNull('flag').SetNull('name').Count()));
  AssertEquals(4, Int(FBooks.CreateQuery('from TBook b where coalesce(:title, b.Title) = b.Title').SetNull('title').Count()));
  AssertEquals(0, Int(FBooks.CreateQuery('from TBook b where :title is not null').SetNull('title').Count()));
  AssertEquals(4, Int(FBooks.CreateQuery('from TBook b where :title is not null').SetText('title', '').Count()));
  AssertEquals(0, Int(FBooks.CreateQuery('from TBook b where lower(:title) = b.Title or -:n = b.Pages or b.Title || :title = b.Title')
    .SetNull('title').SetNull('n').Count()));
  { a date never given is NULL, as it is when it is written }
  AssertEquals(4, Int(FAuthors.CreateQuery('from TAuthor a where :day is null').SetDate('day', Author('x', 0, 0.0).Born).Count()));
  AssertEquals(0, Int(FAuthors.CreateQuery('from TAuthor a where :day is null').SetDate('day', MakeDate(2020, 1, 1)).Count()));
  { what is refused }
  AssertEquals('hql-type: query, column 29: an integer and a text do not go together',
    RunFault(FBooks.CreateQuery('from TBook b where b.id in (:ids)').SetTexts('ids', Texts(['1']))));
  AssertEquals('hql-list-param: query, column 27: the parameter «:ids» is a list: it goes only after «in»',
    RunFault(FBooks.CreateQuery('from TBook b where b.id = :ids').SetIntegers('ids', Ints([1]))));
  AssertEquals('hql-list-param: query, column 18: the parameter «:n» is a list: it goes only after «in»',
    RunFault(FBooks.CreateQuery('from TBook limit :n').SetIntegers('n', Ints([1]))));
  Message := '';
  try
    FBooks.CreateQuery('from TBook b where b.id in :ids').SetIntegers('numbers', Ints([1]));
  except
    on E: EOrmMapping do
      Message := E.Message;
  end;
  AssertEquals('the query has no parameter «:numbers»', Message);
  AssertEquals('hql-syntax', FaultCode(FBooks, 'from TBook b where b.id in b.Pages'));
end;

{ The query language: the small things of HQL. }
procedure TPasbernateTests.QuerySyntax;
var
  Row: TOrmRow;
  Query: TOrmHql;
  Found: TList<TObject>;
begin
  SeedAuthors();
  AssertTrue(FBooks.Save(Book('Il barone', 1, 10)) > 0);
  AssertTrue(FBooks.Save(Book('Il visconte', 1, 20)) > 0);
  AssertTrue(FBooks.Save(Book('La storia', 2, 30)) > 0);
  AssertTrue(FBooks.Save(Book('50% di sconto', 0, 5)) > 0);
  AssertTrue(FBooks.Save(Book('A_B', 0, 7)) > 0);
  NewUnitOfWork();
  { comments, wherever a space can be; not inside a text }
  AssertEquals('La storia', Shelf(FBooks.CreateQuery('/* the long ones */ from TBook b/**/where b.Pages/* * / */> 20 /* ''end */')));
  AssertEquals(0, Int(FBooks.CreateQuery('from TBook b where b.Title = ''/* x */''').Count()));
  AssertEquals('hql-syntax: query, column 12: expected the end of the comment («*/»), found the end of the query', QueryFault('from TBook /* where'));
  AssertEquals('hql-syntax', FaultCode(FBooks, 'from TBook /*/'));
  { select after the rest; a name without "as" }
  AssertEquals('La storia:60|Il visconte:40|', Table(FBooks.CreateQuery(
    'from TBook b where b.Pages > 10 select b.Title, b.Pages * 2 twice order by twice desc')));
  AssertEquals('Calvino:2|', Table(FAuthors.CreateQuery(
    'from TAuthor a join a.Books b group by a.Name having count(b) > 1 select a.Name who, count(b) as many')));
  AssertEquals('Calvino, Morante', Writers(FAuthors.CreateQuery('from TAuthor a join a.Books b where b.Pages >= 10 select distinct a')));
  Row := FBooks.CreateQuery('select b.Title heading, b.Pages from TBook b where b.id = 1').FirstRow();
  AssertEquals('Il barone', Row.AsText(Row.IndexOf('heading')));
  AssertEquals('Morante', Writers(FAuthors.CreateQuery('from TAuthor a where a.id in (from TBook b where b.Pages > 20 select b.Author.id)')));
  AssertEquals('hql-syntax', FaultCode(FBooks, 'select b.Title from TBook b select b.Pages'));
  { the sign plus, the remainder, texts joined }
  AssertEquals('Il visconte, La storia', Shelf(FBooks.CreateQuery('from TBook b where +b.Pages > +(5 + 5)')));
  AssertEquals('50% di sconto, A_B', Shelf(FBooks.CreateQuery('from TBook b where b.Pages % 10 <> 0')));
  AssertEquals('Il visconte:2|La storia:0|', Table(FBooks.CreateQuery('select b.Title, b.Pages % :n from TBook b where b.Pages > 10 order by b.id').SetInteger('n', 3)));
  AssertEquals('-1|', Table(FBooks.CreateQuery('select (b.Pages - 11) % 3 from TBook b where b.id = 1')));
  AssertEquals('Il barone by Calvino|Il visconte by Calvino|', Table(FBooks.CreateQuery(
    'select b.Title || '' by '' || b.Author.Name from TBook b where b.Author.Name || :end = ''Calvino!'' order by b.id').SetText('end', '!')));
  AssertEquals('hql-type', FaultCode(FBooks, 'from TBook b where b.Title || b.Pages = ''x'''));
  AssertEquals('hql-type', FaultCode(FBooks, 'from TBook b where +b.Title = ''x'''));
  AssertEquals('hql-type', FaultCode(FAuthors, 'from TAuthor a where a.Rating % 2 = 1'));
  { a value joined with NULL is NULL, on every database }
  AssertEquals(2, Int(FBooks.CreateQuery('from TBook b left join b.Author a where b.Title || a.Name is null').Count()));
  AssertEquals(0, Int(FBooks.CreateQuery('from TBook b where b.Title || b.Author.Name is null').Count()));
  { like with its escape, and without looking at the case }
  AssertEquals('50% di sconto', Shelf(FBooks.CreateQuery('from TBook b where b.Title like ''%!%%'' escape ''!''')));
  AssertEquals('A_B', Shelf(FBooks.CreateQuery('from TBook b where b.Title like :pattern escape :sign').SetText('pattern', '%\_%').SetText('sign', '\')));
  AssertEquals('A_B', Shelf(FBooks.CreateQuery('from TBook b where b.Title like ''Aè_B'' escape ''è''')));
  AssertEquals('Il barone, Il visconte, La storia, A_B', Shelf(FBooks.CreateQuery('from TBook b where b.Title not like ''%#%%'' escape ''#''')));
  AssertEquals('Il barone, Il visconte', Shelf(FBooks.CreateQuery('from TBook b where b.Title ilike ''IL %''')));
  AssertEquals('La storia, 50% di sconto, A_B', Shelf(FBooks.CreateQuery('from TBook b where b.Title not ilike :pattern').SetText('pattern', 'iL %')));
  AssertEquals('A_B', Shelf(FBooks.CreateQuery('from TBook b where b.Title ilike ''a|_b'' escape ''|''')));
  AssertEquals('hql-escape: query, column 47: after «escape» goes one character, and with «ilike» not a letter',
    QueryFault('from TBook b where b.Title like ''x!!%'' escape ''!!'''));
  AssertEquals('hql-escape', FaultCode(FBooks, 'from TBook b where b.Title like ''x'' escape '''''));
  AssertEquals('hql-escape', FaultCode(FBooks, 'from TBook b where b.Title ilike ''x'' escape ''X'''));
  AssertEquals('hql-escape', Copy(RunFault(FBooks.CreateQuery('from TBook b where b.Title like ''x'' escape :sign').SetText('sign', 'ab')), 0, 10));
  AssertEquals('hql-type', FaultCode(FBooks, 'from TBook b where b.Pages ilike ''1%'''));
  AssertEquals('hql-syntax', FaultCode(FBooks, 'from TBook b where b.Title like ''x'' escape b.Title'));
  { where the rows with no value go }
  AssertEquals('Calandra, Buzzati, Morante, Calvino', Writers(FAuthors.CreateQuery('from TAuthor a order by a.Born nulls first')));
  AssertEquals('Buzzati, Morante, Calvino, Calandra', Writers(FAuthors.CreateQuery('from TAuthor a order by a.Born asc nulls last')));
  AssertEquals('Calandra, Calvino, Morante, Buzzati', Writers(FAuthors.CreateQuery('from TAuthor a order by a.Born desc nulls first')));
  AssertEquals('Calvino, Morante, Buzzati, Calandra', Writers(FAuthors.CreateQuery('from TAuthor a order by a.Born desc nulls last')));
  AssertEquals('Calandra, Buzzati, Morante, Calvino', Writers(FAuthors.CreateQuery(
    'select distinct a from TAuthor a left join a.Books b order by a.Born nulls first')));
  AssertEquals('A_B, 50% di sconto, Il visconte, Il barone, La storia', Shelf(FBooks.CreateQuery(
    'from TBook b left join b.Author a order by a.Name || :end nulls first, b.Title desc').SetText('end', 'x')));
  AssertEquals('Il visconte, Il barone, La storia', Shelf(FBooks.CreateQuery(
    'from TBook b order by b.Author.Name || :end nulls first, b.Title desc').SetText('end', 'x')));
  AssertEquals('Calandra:null|Buzzati:null|Morante:30|Calvino:20|', Table(FAuthors.CreateQuery(
    'select a.Name, max(b.Pages) as longest from TAuthor a left join a.Books b group by a.Name order by longest desc nulls first, a.Name desc')));
  AssertEquals('Calvino:20|Morante:30|Buzzati:null|Calandra:null|', Table(FAuthors.CreateQuery(
    'select a.Name, max(b.Pages) from TAuthor a left join a.Books b group by a.Name order by max(b.Pages) nulls last, 1')));
  AssertEquals('Calvino:20|Morante:30|Buzzati:null|Calandra:null|', Table(FAuthors.CreateQuery(
    'select a.Name, (select max(b.Pages) from TBook b where b.Author = a) longest from TAuthor a order by longest nulls last, a.Name')));
  AssertEquals('null|1906-03-09|1912-03-09|1923-03-09|', Table(FAuthors.CreateQuery('select distinct a.Born from TAuthor a order by a.Born nulls first')));
  AssertEquals('hql-syntax', FaultCode(FAuthors, 'from TAuthor a order by a.Born nulls'));
  { the position of what is selected }
  AssertEquals('La storia:30|Il visconte:20|', Table(FBooks.CreateQuery('select b.Title, b.Pages from TBook b where b.Pages > 10 order by 2 desc, 1')));
  AssertEquals('A_B, 50% di sconto', Shelf(FBooks.CreateQuery('from TBook b where b.Pages < 10 order by 1 desc')));
  AssertEquals('hql-order-position: query, column 44: «order by 3»: a number here is the position, from 1, of what is selected',
    QueryFault('select b.Title, b.id from TBook b order by 3'));
  AssertEquals('hql-order-position', FaultCode(FBooks, 'from TBook b order by 2'));
  AssertEquals('hql-order-position', FaultCode(FBooks, 'select b.Title from TBook b order by 0'));
  { limit and offset in the text: numbers or parameters; SetMax and SetFirst take their place, one by one }
  AssertEquals('50% di sconto, A_B', Shelf(FBooks.CreateQuery('from TBook b order by b.Pages limit 2')));
  Query := FBooks.CreateQuery('from TBook b order by b.Pages limit 2 offset 1');
  AssertEquals('A_B, Il barone', Shelf(Query));
  AssertEquals('A_B', TBook(Query.First()).Title);
  AssertEquals(5, Int(Query.Count()));
  AssertEquals('A_B, Il barone, Il visconte', Shelf(Query.SetMax(3)));
  AssertEquals('Il barone, Il visconte, La storia', Shelf(Query.SetFirst(2)));
  AssertEquals('50% di sconto, A_B', Shelf(FBooks.CreateQuery('from TBook b order by b.Pages limit 2 offset 1').SetFirst(0)));
  AssertEquals('Il visconte, La storia', Shelf(FBooks.CreateQuery('from TBook b order by b.Pages offset 3 rows')));
  AssertEquals('Il visconte:20|', Table(FBooks.CreateQuery(
    'select b.Title, b.Pages from TBook b order by b.Pages limit :many offset :skipped').SetInteger('many', 1).SetInteger('skipped', 3)));
  AssertEquals('Il visconte', FBooks.CreateQuery('select b.Title from TBook b order by b.Pages offset 3').FirstRow().AsText(0));
  AssertEquals('Il barone, Il visconte', Shelf(FBooks.CreateQuery('from TBook limit 2')));
  AssertEquals('', Shelf(FBooks.CreateQuery('from TBook limit 0')));
  AssertTrue(FBooks.CreateQuery('from TBook limit 0').First() = nil);
  AssertTrue(FBooks.CreateQuery('select b.Title from TBook b limit 0').FirstRow() = nil);
  Found := TList<TObject>.Create();
  FAuthors.CreateQuery('from TAuthor a left join fetch a.Books order by a.Name desc limit 2').List(Found);
  AssertEquals('Morante 1, Calvino 2', TAuthor(Found[0]).Name + ' ' + IntToStr(TAuthor(Found[0]).Books.Count) + ', '
    + TAuthor(Found[1]).Name + ' ' + IntToStr(TAuthor(Found[1]).Books.Count));
  { the words are still names where nothing else is possible }
  AssertEquals('La storia', Shelf(FBooks.CreateQuery('from TBook limit where limit.Pages > 20 order by limit.Pages limit 1')));
  AssertEquals('La storia', Shelf(FBooks.CreateQuery('from TBook offset join offset.Author nulls where nulls.Rating > 4.6 order by nulls.Name nulls last')));
  AssertEquals('5:7|', Table(FBooks.CreateQuery('select min(escape.Pages) as limit, 7 ilike from TBook escape order by limit')));
  { what is refused }
  AssertEquals('hql-param-missing: the parameter «:many» of the query has no value', RunFault(FBooks.CreateQuery('from TBook limit :many')));
  AssertEquals('hql-type: query, column 18: «limit» and a text do not go together',
    RunFault(FBooks.CreateQuery('from TBook limit :many').SetText('many', '3')));
  AssertEquals('negative-range', Copy(RunFault(FBooks.CreateQuery('from TBook offset :n').SetInteger('n', -1)), 0, 14));
  AssertEquals('hql-syntax: query, column 34: expected a whole number or a parameter, found «-»', QueryFault('from TBook b order by b.id limit -1'));
  AssertEquals('hql-syntax', FaultCode(FBooks, 'from TBook limit 2 order by Pages'));
  AssertEquals('hql-syntax', FaultCode(FAuthors, 'from TAuthor a where a.id in (select b.id from TBook b limit b.id)'));
  { in a fixed filter: what is the same on every database, and a condition is all it can be }
  AssertEquals('', FilterFault('Pages % 2 = 1 and Title ilike :title and Pages not in :pages and Pages not in () /* all */'));
  AssertEquals('TBook: the fixed filter «from TBook where Pages > 1 limit 2»: there is no place for «limit» in a fixed filter', FilterFault('Pages > 1 limit 2'));
  AssertTrue(Pos('«||»', FilterFault('Title || Title = Title')) >= 0);
  AssertTrue(Pos('«select»', FilterFault('Pages > 1 select Pages')) >= 0);
  NewUnitOfWork();
end;

{ The query language: a Boolean alone, as a number and as two texts; is true, is false. }
procedure TPasbernateTests.QueryBooleans;
var
  Round: Int;
begin
  for Round := 1 to 2 do
  begin
    Run('delete from pb_authors');
    NewUnitOfWork();
    if Round = 2 then
    begin
      GTrueText := 'yes';
      GFalseText := 'no';
      OrmMappingsChanged();
    end;
    SeedAuthors();
    { Calvino and Morante active, Buzzati not, Calandra nobody knows }
    if Round = 1 then
    begin
      Run('update pb_authors set active = 0 where name = ''Buzzati''');
      Run('update pb_authors set active = null where name = ''Calandra''');
    end
    else
    begin
      Run('update pb_authors set note = ''no'' where name = ''Buzzati''');
      Run('update pb_authors set note = null where name = ''Calandra''');
    end;
    NewUnitOfWork();
    AssertEquals('Calvino, Morante', Writers(FAuthors.CreateQuery('from TAuthor a where a.Active')));
    AssertEquals('Buzzati', Writers(FAuthors.CreateQuery('from TAuthor where not Active')));
    AssertEquals('Morante', Writers(FAuthors.CreateQuery('from TAuthor a where a.Rating > 4.6 and (a.Active)')));
    AssertEquals('Calvino, Morante, Calandra', Writers(FAuthors.CreateQuery('from TAuthor a where a.Active or a.Born is null')));
    AssertEquals('Calvino, Morante', Writers(FAuthors.CreateQuery('from TAuthor a where a.Active is true')));
    AssertEquals('Buzzati, Calandra', Writers(FAuthors.CreateQuery('from TAuthor a where a.Active is not true')));
    AssertEquals('Buzzati, Calandra', Writers(FAuthors.CreateQuery('from TAuthor a where not (a.Active is true)')));
    AssertEquals('Buzzati', Writers(FAuthors.CreateQuery('from TAuthor a where a.Active is false')));
    AssertEquals('Calvino, Morante, Calandra', Writers(FAuthors.CreateQuery('from TAuthor a where a.Active is not false')));
    AssertEquals('Buzzati', Writers(FAuthors.CreateQuery('from TAuthor a where not (a.Active is not false)')));
    AssertEquals('Calvino, Morante, Calandra', Writers(FAuthors.CreateQuery('from TAuthor a where coalesce(a.Active, true)')));
    AssertEquals('Buzzati, Calandra', Writers(FAuthors.CreateQuery('from TAuthor a where not coalesce(a.Active, :flag)').SetBoolean('flag', False)));
    AssertEquals('Calvino, Morante', Writers(FAuthors.CreateQuery(
      'from TAuthor a where (select x.Active from TAuthor x where x.id = a.id)')));
    { read back as a Boolean, however it is stored }
    AssertTrue(FAuthors.CreateQuery('select coalesce(a.Active, false) from TAuthor a where a.Name = ''Calvino''').FirstRow().AsBoolean(0));
    AssertFalse(FAuthors.CreateQuery('select coalesce(a.Active, false) from TAuthor a where a.Name = ''Calandra''').FirstRow().AsBoolean(0));
  end;
  GTrueText := '';
  GFalseText := '';
  OrmMappingsChanged();
  NewUnitOfWork();
  { constants and parameters }
  AssertEquals(4, Int(FAuthors.CreateQuery('from TAuthor a where true').Count()));
  AssertEquals(0, Int(FAuthors.CreateQuery('from TAuthor a where not true or false').Count()));
  AssertEquals(4, Int(FAuthors.CreateQuery('from TAuthor a where :all or a.Name = ''x''').SetBoolean('all', True).Count()));
  AssertEquals(0, Int(FAuthors.CreateQuery('from TAuthor a where :all is not true').SetBoolean('all', True).Count()));
  AssertEquals(4, Int(FAuthors.CreateQuery('from TAuthor a where :all is not true').SetNull('all').Count()));
  AssertEquals(4, Int(FAuthors.CreateQuery('from TAuthor a where false is false and true is not false').Count()));
  { through a link, in the condition of a join and in having }
  Run('insert into pb_books (title, author_id, pages) select name, id, 10 from pb_authors');
  Run('update pb_authors set active = 1');
  Run('update pb_authors set active = 0 where name = ''Morante''');
  NewUnitOfWork();
  AssertEquals('Buzzati, Calandra, Calvino', Shelf(FBooks.CreateQuery('from TBook b where b.Author.Active order by b.Title')));
  AssertEquals('Morante', Shelf(FBooks.CreateQuery('from TBook b join b.Author a on not a.Active')));
  AssertEquals('Morante|', Table(FAuthors.CreateQuery('select a.Name from TAuthor a group by a.Name having not max(a.Active)')));
  { what is refused }
  AssertEquals('hql-not-condition', FaultCode(FAuthors, 'from TAuthor a where a.Name'));
  AssertEquals('hql-not-condition', FaultCode(FAuthors, 'from TAuthor a where a.Active and 1'));
  AssertEquals('hql-type', FaultCode(FAuthors, 'from TAuthor a where a.Name is true'));
  AssertEquals('hql-not-value', FaultCode(FAuthors, 'from TAuthor a where (a.Rating > 1) is true'));
  AssertEquals('hql-not-condition', Copy(RunFault(FAuthors.CreateQuery('from TAuthor a where :x').SetInteger('x', 1)), 0, 17));
end;

procedure TPasbernateTests.QuerySameValuesOnSqlite;
begin
  Open(FFolder + '/same.sqlite');
  QuerySameValues();
end;

procedure TPasbernateTests.QueryCaseOnSqlite;
begin
  Open(FFolder + '/case.sqlite');
  QueryCase();
end;

procedure TPasbernateTests.QueryFunctionsOnSqlite;
begin
  Open(FFolder + '/functions.sqlite');
  QueryFunctions();
end;

procedure TPasbernateTests.QueryDatesOnSqlite;
begin
  Open(FFolder + '/dates.sqlite');
  QueryDates();
end;

{ The rows of a query, as Table writes them. What is wrong is kept: the test says it all together. }
procedure TPasbernateTests.SaysOf(const Expected: string; Query: TOrmHql);
var
  Got: string;
begin
  try
    Got := Table(Query);
  except
    on E: Exception do
      Got := E.Message;
  end;
  if Got <> Expected then
    FWrong := FWrong + #10 + 'expected ' + Expected + ' got ' + Got;
end;

{ An expression on the first book: «Il barone», by Calvino (born on 1923-03-09), 10 pages. }
procedure TPasbernateTests.Says(const Expected, Expression: string);
var
  Before: string;
begin
  Before := FWrong;
  try
    SaysOf(Expected + '|', FBooks.CreateQuery('select ' + Expression + ' from TBook b where b.id = 1'));
  except
    on E: Exception do
      FWrong := FWrong + #10 + E.Message;
  end;
  if FWrong <> Before then
    FWrong := FWrong + ' for ' + Expression;
end;

{ The query language: a value written twice, in what is selected and in "group by", is one for the database. }
procedure TPasbernateTests.QuerySameValues;
begin
  FWrong := '';
  SeedAuthors();
  AssertTrue(FBooks.Save(Book('Il barone', 1, 10)) > 0);
  AssertTrue(FBooks.Save(Book('Il visconte', 1, 12)) > 0);
  AssertTrue(FBooks.Save(Book('La storia', 2, 30)) > 0);
  AssertTrue(FBooks.Save(Book('La storia', 2, 31)) > 0);
  NewUnitOfWork();
  { texts and numbers, written and given; twice as the order, by itself and inside another expression }
  SaysOf('Il baronex:1|Il viscontex:1|La storiax:2|', FBooks.CreateQuery(
    'select b.Title || ''x'', count(*) from TBook b group by b.Title || ''x'' order by b.Title || ''x'''));
  SaysOf('1:2|3:2|', FBooks.CreateQuery('select b.Pages / 10, count(*) from TBook b group by b.Pages / 10 order by 1'));
  SaysOf('3:61|1:22|', FBooks.CreateQuery(
    'select b.Pages / :ten, sum(b.Pages) from TBook b group by b.Pages / :ten order by b.Pages / :ten desc').SetInteger('ten', 10));
  SaysOf('La storia!?:10|', FBooks.CreateQuery(
    'select b.Title || :mark || ''?'', length(b.Title || :mark) from TBook b group by b.Title || :mark having b.Title || :mark like ''La%''')
    .SetText('mark', '!'));
  { the alias or not, the case of the names, a name for the value: the same expression }
  SaysOf('7:3|1:1|', FBooks.CreateQuery(
    'select Pages % 3 * 0 + 7 - 6 * (b.pages % 2) as odd, count(*) from TBook b group by b.Pages % 3 * 0 + 7 - 6 * (b.Pages % 2) order by odd desc'));
  { inside a sum it is the value of each row }
  SaysOf('11:11|13:13|31:63|', FBooks.CreateQuery(
    'select min(b.Pages + 1), sum(b.Pages + 1) from TBook b group by left(b.Title, 4 + 5), b.Author.Name order by 1'));
  SaysOf('1:2|3:6|', FBooks.CreateQuery('select b.Pages / 10, sum(b.Pages / 10) from TBook b group by b.Pages / 10 order by 1'));
  { a case, and a linked property; rows with no value last }
  SaysOf('long:2|short:2|', FBooks.CreateQuery(
    'select case when b.Pages > 20 then ''long'' else ''short'' end, count(*) from TBook b '
    + 'group by case when b.Pages > 20 then ''long'' else ''short'' end order by 1'));
  SaysOf('1906-03-09-:0|1912-03-09-:2|1923-03-09-:2|null:0|', FAuthors.CreateQuery(
    'select str(a.Born) || ''-'', count(b) from TAuthor a left join a.Books b group by str(a.Born) || ''-'' order by str(a.Born) || ''-'' nulls last'));
  { a subquery that groups, and the class around it }
  SaysOf('Morante|', FAuthors.CreateQuery(
    'select a.Name from TAuthor a where a.id in (select b.AuthorId + 0 from TBook b group by b.AuthorId + 0 having max(b.Pages) + (b.AuthorId + 0) * 0 > :most)')
    .SetInteger('most', 20));
  { distinct wants the order among what is selected }
  SaysOf('Xl visconte|Xl barone|Xa storia|', FBooks.CreateQuery(
    'select distinct ''X'' || substring(b.Title, 2) from TBook b order by ''X'' || substring(b.Title, 2) desc').SetMax(3));
  SaysOf('b.3|b.1|', FBooks.CreateQuery(
    'select distinct concat(:sign, str(b.Pages / 10)) from TBook b order by concat(:sign, str(b.Pages / 10)) desc').SetText('sign', 'b.'));
  { a formula with a parameter, selected and grouped by }
  GFormula := 'case when {alias}.pages >= :thick then 1 else 0 end';
  OrmMappingsChanged();
  try
    NewUnitOfWork();
    FBooks.FormulaInteger('thick', 20);
    SaysOf('0:2|1:2|', FBooks.CreateQuery('select b.Weight, count(*) from TBook b group by b.Weight order by b.Weight'));
    SaysOf('5:2|6:2|', FBooks.CreateQuery('select b.Weight + 5, count(*) from TBook b group by b.Weight order by b.Weight'));
  finally
    GFormula := '';
    OrmMappingsChanged();
  end;
  NewUnitOfWork();
  AssertEquals('', FWrong);
end;

{ The query language: case, in its two forms; a division between whole numbers. }
procedure TPasbernateTests.QueryCase;
var
  Turn: Int;
begin
  FWrong := '';
  SeedAuthors();
  AssertTrue(FBooks.Save(Book('Il barone', 1, 10)) > 0);
  AssertTrue(FBooks.Save(Book('La storia', 2, 30)) > 0);
  AssertTrue(FBooks.Save(Book('Anonimo', 0, 5)) > 0);
  NewUnitOfWork();
  SaysOf('short|long|tiny|', FBooks.CreateQuery(
    'select case when b.Pages > 20 then ''long'' when b.Pages > 5 then ''short'' else ''tiny'' end from TBook b order by b.id'));
  SaysOf('ten|thirty|null|', FBooks.CreateQuery(
    'select case b.Pages when 10 then ''ten'' when :other then :name end from TBook b order by b.id').SetInteger('other', 30).SetText('name', 'thirty'));
  { what it gives: parameters only, null, a property or a number with decimals }
  SaysOf('a|b|b|', FBooks.CreateQuery('select case when b.Pages = 10 then :one else :two end from TBook b order by b.id').SetText('one', 'a').SetText('two', 'b'));
  SaysOf('1|2|2|', FBooks.CreateQuery('select case when b.Pages = 10 then :one else :two end from TBook b order by b.id').SetInteger('one', 1).SetInteger('two', 2));
  Says('null', 'case when b.Pages = 10 then null else b.Title end');
  Says('null', 'case when b.Pages = 10 then null end');
  Says('10', 'case when b.Pages = 10 then b.Pages else 0.5 end');
  Says('2.5', 'case when b.Pages = 10 then b.Pages else 0.5 end / 4');
  Says('0.5', 'case when b.Pages > 10 then b.Pages else 0.5 end');
  Says('-3', '-case when b.Pages = 10 then 3 else 4 end');
  Says('ok', 'case when b.Pages = 10 then case b.Title when ''Il barone'' then ''ok'' end end');
  Says('1906-03-09', 'case when b.Pages = 10 then (select min(a.Born) from TAuthor a) end');
  { inside a sum, in a condition, in the order }
  SaysOf('1:40:2|', FBooks.CreateQuery(
    'select sum(case when b.Pages > 20 then 1 else 0 end), sum(case when b.Author is null or b.AuthorId = 0 then 0 else b.Pages end), '
    + 'count(case when b.Pages >= 10 then 1 end) from TBook b'));
  SaysOf('3|', FBooks.CreateQuery('select sum(case when b.Pages > 20 then :many else :few end) from TBook b').SetInteger('many', 3).SetInteger('few', 0));
  AssertEquals('Anonimo, La storia', Shelf(FBooks.CreateQuery(
    'from TBook b where case when b.Pages > 20 then 1 when b.Pages < 10 then 1 else 0 end = 1 order by case b.Title when ''Anonimo'' then 0 else 1 end')));
  AssertEquals('La storia, Anonimo', Shelf(FBooks.CreateQuery('from TBook b where case b.Title when ''Il barone'' then false else true end')));
  { an unknown condition goes to the next one, also under a not }
  AssertEquals('Calvino, Morante, Buzzati', Writers(FAuthors.CreateQuery(
    'from TAuthor a where not (case when a.Born > :day then 0 when a.Born <= :day then 0 else 1 end = 1)').SetDate('day', MakeDate(1910, 1, 1))));
  { Booleans, as numbers and as two texts }
  for Turn := 1 to 2 do
  begin
    if Turn = 2 then
    begin
      GTrueText := 'yes';
      GFalseText := 'no';
      OrmMappingsChanged();
      Run('update pb_authors set note = ''no''');
      Run('update pb_authors set note = ''yes'' where name = ''Calvino''');
    end
    else
      Run('update pb_authors set active = 0 where name <> ''Calvino''');
    NewUnitOfWork();
    AssertEquals('Calvino, Buzzati', Writers(FAuthors.CreateQuery('from TAuthor a where case when a.Name = ''Buzzati'' then true else a.Active end')));
    AssertEquals('Morante, Buzzati', Writers(FAuthors.CreateQuery(
      'from TAuthor a where case a.Active when true then 1 when false then 2 end = 2 and a.Born is not null')));
    AssertEquals('Calvino', Writers(FAuthors.CreateQuery('from TAuthor a where nullif(a.Active, false) is not null')));
    AssertEquals('Calvino, Buzzati', Writers(FAuthors.CreateQuery(
      'from TAuthor a where case when a.Name = ''Buzzati'' then ifnull(nullif(a.Active, false), true) else a.Active end')));
    AssertEquals('Calvino, Buzzati', Writers(FAuthors.CreateQuery(
      'from TAuthor a where case when a.Name = ''Buzzati'' then case when a.Born is null then false else true end else a.Active end')));
  end;
  GTrueText := '';
  GFalseText := '';
  OrmMappingsChanged();
  NewUnitOfWork();
  { a whole number divided by a whole number, on every database }
  Says('3', 'b.Pages / 3');
  Says('-3', '-b.Pages / 3');
  Says('3', '(b.Pages - 3) / 2');
  Says('2.5', 'b.Pages / 4.0');
  Says('1', '3 / 2');
  SaysOf('22|', FBooks.CreateQuery('select sum(b.Pages) / 2 from TBook b'));
  AssertEquals('Il barone, Anonimo', Shelf(FBooks.CreateQuery('from TBook b where b.Pages / 20 = 0')));
  SaysOf('1.5|', FBooks.CreateQuery('select b.Pages / :n from TBook b where b.id = 2').SetFloat('n', 20));
  { the word is still a name where it is followed by a point or by a sign }
  AssertEquals('La storia', Shelf(FBooks.CreateQuery('from TBook case where case.Pages > 20 order by case.Title')));
  { what is refused }
  AssertEquals('hql-type: query, column 46: a text and an integer do not go together', QueryFault('select case when b.Pages = 1 then ''x'' else   1 end from TBook b'));
  AssertEquals('hql-type', FaultCode(FBooks, 'select case b.Pages when ''x'' then 1 end from TBook b'));
  AssertEquals('hql-not-condition', FaultCode(FBooks, 'select case when b.Pages then 1 end from TBook b'));
  AssertEquals('hql-syntax: query, column 37: expected «end», found «from»', QueryFault('select case when b.Pages = 1 then 1 from TBook b'));
  AssertEquals('hql-syntax: query, column 15: expected «when», found «end»', QueryFault('select case 1 end from TBook b'));
  AssertEquals('hql-null-compare', FaultCode(FBooks, 'select case b.Pages when null then 1 end from TBook b'));
  { in a fixed filter it is the same text for every database, with whole numbers and Booleans only }
  AssertEquals('', FilterFault('case when Pages / 2 > 3 then Pages else 0 end > 0 and coalesce(Pages, 1) = abs(Pages)'));
  AssertTrue(Pos('a value is a whole number, true or false', FilterFault('case when Pages > 3 then ''x'' else ''y'' end = ''x''')) >= 0);
  AssertTrue(Pos('there is no place for «left» in a fixed filter', FilterFault('left(Title, 2) = :start')) >= 0);
  AssertTrue(Pos('a value is a whole number, true or false', FilterFault('year(:day) = 1')) < 0);
  AssertTrue(Pos('there is no place for «year» in a fixed filter', FilterFault('year(:day) = 1')) >= 0);
  AssertTrue(Pos('a value is a whole number, true or false', FilterFault('local date = :day')) >= 0);
  GWhere := 'case when Pages / 20 = 0 then 1 else 0 end = 1';
  OrmMappingsChanged();
  try
    NewUnitOfWork();
    AssertEquals('Il barone, Anonimo', Shelf(FBooks.CreateQuery('from TBook')));
  finally
    GWhere := '';
    OrmMappingsChanged();
  end;
  NewUnitOfWork();
  AssertEquals('', FWrong);
end;

{ The query language: the functions on texts and numbers, with the same result on every database. }
procedure TPasbernateTests.QueryFunctions;
begin
  FWrong := '';
  SeedAuthors();
  AssertTrue(FBooks.Save(Book('Il barone', 1, 10)) > 0);
  AssertTrue(FBooks.Save(Book('  Perché no  ', 0, 7)) > 0);
  Run('insert into pb_books (title, author_id, pages) values (null, 0, null)');
  NewUnitOfWork();
  { ---- texts ---- }
  Says('Il barone by Calvino', 'concat(b.Title, '' by '', b.Author.Name)');
  Says('ab', 'concat(''a'', ''b'')');
  SaysOf('null|', FBooks.CreateQuery('select concat(''a'', b.Title) from TBook b where b.id = 3'));
  Says('barone', 'substring(b.Title, 4)');
  Says('bar', 'substring(b.Title, 4, 3)');
  Says('barone', 'substring(b.Title from 4)');
  Says('bar', 'substring(b.Title from 4 for 3)');
  Says('', 'substring(b.Title, 40, 3)');
  SaysOf('ché|', FBooks.CreateQuery('select substring(trim(b.Title), :from, :many) from TBook b where b.id = 2').SetInteger('from', 4).SetInteger('many', 3));
  Says('Il', 'left(b.Title, 2)');
  Says('Il barone', 'left(b.Title, 50)');
  Says('', 'left(b.Title, 0)');
  Says('one', 'right(b.Title, 3)');
  Says('Il barone', 'right(b.Title, 50)');
  Says('', 'right(b.Title, 0)');
  Says('4', 'locate(''bar'', b.Title)');
  Says('0', 'locate(''zz'', b.Title)');
  Says('9', 'locate(''e'', b.Title, 5)');
  Says('0', 'locate(''bar'', b.Title, 5)');
  Says('4', 'position(''bar'' in b.Title)');
  Says('bar', 'substring(b.Title, position(''bar'' in b.Title), length(''bar''))');
  Says('Il bArone', 'replace(b.Title, ''a'', ''A'')');
  Says('Ilbarone', 'replace(b.Title, '' '', '''')');
  SaysOf('Perché no|', FBooks.CreateQuery('select trim(b.Title) from TBook b where b.id = 2'));
  SaysOf('Perché no  .|', FBooks.CreateQuery('select trim(leading from b.Title) || ''.'' from TBook b where b.id = 2'));
  SaysOf('  Perché no|', FBooks.CreateQuery('select trim(trailing from b.Title) from TBook b where b.id = 2'));
  SaysOf('Perché no|', FBooks.CreateQuery('select trim(both from b.Title) from TBook b where b.id = 2'));
  Says('l barone', 'trim(leading ''I'' from b.Title)');
  Says('Il baron', 'trim(trailing ''e'' from b.Title)');
  Says('bcb', 'trim(both ''a'' from ''aabcbaa'')');
  Says('bcb', 'trim(''a'' from ''aabcbaa'')');
  SaysOf('bc|', FBooks.CreateQuery('select trim(:sign from ''èèbcè'') from TBook b where b.id = 1').SetText('sign', 'è'));
  Says('007', 'pad(''7'' with 3 leading ''0'')');
  Says('7..', 'pad(''7'' with 3 trailing ''.'')');
  Says('  7', 'pad(''7'' with 3 leading)');
  Says('Il', 'pad(b.Title with 2 leading)');
  Says('Il', 'pad(b.Title with 2 trailing ''.'')');
  Says('ababab', 'repeat(''ab'', 3)');
  Says('', 'repeat(''ab'', 0)');
  Says('IL BARONE:il barone:9', 'upper(b.Title), lower(b.Title), length(b.Title)');
  { ---- what can be null ---- }
  Says('null:10', 'nullif(b.Pages, 10), nullif(b.Pages, 11)');
  Says('null', 'nullif(b.Title, ''Il barone'')');
  SaysOf('none:0|', FBooks.CreateQuery('select ifnull(b.Title, ''none''), ifnull(b.Pages, 0) from TBook b where b.id = 3'));
  SaysOf('0.5|', FBooks.CreateQuery('select coalesce(b.Pages, 0.5) from TBook b where b.id = 3'));
  Says('7:10', 'least(b.Pages, 7, 12), greatest(b.Pages, 7)');
  Says('a:b', 'least(''b'', ''a''), greatest(''b'', ''a'')');
  Says('10.5', 'greatest(b.Pages, 10.5)');
  SaysOf('null:null|', FBooks.CreateQuery('select least(b.Pages, 7), greatest(1, b.Pages) from TBook b where b.id = 3'));
  SaysOf('null|', FBooks.CreateQuery('select greatest(b.Pages, :none) from TBook b where b.id = 1').SetNull('none'));
  { ---- numbers ---- }
  Says('3:3:2.5', 'abs(7 - b.Pages), abs(3), abs(-2.5)');
  Says('1:-1', 'mod(b.Pages, 3), mod(-b.Pages, 3)');
  Says('1:-1:0:-1', 'sign(b.Pages), sign(-b.Pages), sign(b.Pages - 10), sign(-0.5)');
  Says('4:8:0.25', 'sqrt(b.Pages + 6), power(2, 3), power(2, -2)');
  Says('10:2:-3', 'floor(b.Pages), floor(2.7), floor(-2.1)');
  Says('10:3:-2', 'ceiling(b.Pages), ceiling(2.1), ceiling(-2.7)');
  Says('10:3:-3:2:3', 'round(b.Pages), round(2.5), round(-2.5), round(2.4), round(2.6)');
  Says('1.3:-1.3:2.35', 'round(1.25, 1), round(-1.25, 1), round(2.349, 2)');
  Says('2.5', 'ceiling(4.2) / 2');
  Says('3.5', 'round(b.Pages / 4.0 + 4) / 2');
  Says('5', 'power(b.Pages, 1) / 2');
  SaysOf('null:null:null|', FBooks.CreateQuery('select abs(b.Pages), round(b.Pages / 2.0), sign(b.Pages) from TBook b where b.id = 3'));
  SaysOf('null:null:null|', FBooks.CreateQuery('select abs(:none), lower(:none), left(:none, 1) from TBook b where b.id = 1').SetNull('none'));
  { ---- from a type to another ---- }
  Says('10!:10', 'str(b.Pages) || ''!'', cast(b.Pages as String)');
  Says('2.5:3:x', 'str(2.5), str(3.0), str(''x'')');
  Says('42:2:-2', 'cast(''42'' as Integer), cast(2.7 as Int64), cast(-2.7 as Long)');
  Says('2.5:5', 'cast(''2.5'' as Double), cast(b.Pages as Float64) / 2');
  Says('1923-03-09', 'str(b.Author.Born)');
  AssertEquals('Il barone', Shelf(FBooks.CreateQuery('from TBook b where str(b.Pages) = ''10''')));
  AssertEquals('Il barone', Shelf(FBooks.CreateQuery('from TBook b where b.Title <> str(b.Pages) and b.Title || str(b.Pages) = :both').SetText('both', 'Il barone10')));
  { more than one function around parameters only }
  SaysOf('il b:7:3|', FBooks.CreateQuery(
    'select lower(left(:text, :four)), greatest(:four, :seven), round(:half + 0.5) from TBook b where b.id = 1')
    .SetText('text', 'Il barone').SetInteger('four', 4).SetInteger('seven', 7).SetFloat('half', 2.1));
  SaysOf('La baroneLa barone|', FBooks.CreateQuery(
    'select repeat(replace(:text, :old, :new), 2) from TBook b where b.id = 1').SetText('text', 'Il barone').SetText('old', 'Il').SetText('new', 'La'));
  { grouped by a function that binds a text of its own on SQLite }
  SaysOf('2.5-2.5-:2|', FBooks.CreateQuery(
    'select repeat(str(2.5) || ''-'', 2), count(*) from TBook b where b.Pages > 0 group by repeat(str(2.5) || ''-'', 2), left(''abc'', 2)'));
  { in conditions, on both sides }
  AssertEquals('Il barone', Shelf(FBooks.CreateQuery('from TBook b where lower(left(b.Title, 2)) = ''il'' and length(replace(b.Title, '' '', '''')) = 8')));
  AssertEquals('Il barone', Shelf(FBooks.CreateQuery('from TBook b where b.Title like concat(:start, ''%'')').SetText('start', 'Il')));
  AssertEquals('Il barone', Shelf(FBooks.CreateQuery('from TBook b where b.Pages in (greatest(:a, :b), abs(:a))').SetInteger('a', 3).SetInteger('b', 10)));
  AssertEquals('Il barone', Shelf(FBooks.CreateQuery('from TBook b where b.Title = coalesce(:a, ''Il '') || substring(b.Title, 4)').SetNull('a')));
  { what is refused, before the database is asked }
  AssertEquals('hql-type: query, column 30: substring and an integer do not go together', QueryFault('from TBook b where substring(b.Pages, 1) = ''x'''));
  AssertEquals('hql-type', FaultCode(FBooks, 'from TBook b where left(b.Title, ''x'') = ''x'''));
  AssertEquals('hql-type', FaultCode(FBooks, 'from TBook b where abs(b.Title) = 1'));
  AssertEquals('hql-type', FaultCode(FBooks, 'from TBook b where greatest(b.Title, 1) = 1'));
  AssertEquals('hql-type', FaultCode(FBooks, 'from TBook b where nullif(b.Title, 1) = ''x'''));
  AssertEquals('hql-type', FaultCode(FBooks, 'from TBook b where mod(b.Pages, 2.5) = 1'));
  AssertEquals('hql-type', FaultCode(FAuthors, 'from TAuthor a where str(a.Active) = ''1'''));
  AssertEquals('hql-arguments: query, column 20: substring takes «substring(text, start [, length])»', QueryFault('from TBook b where substring(b.Title) = ''x'''));
  AssertEquals('hql-arguments: query, column 20: lower takes one text', QueryFault('from TBook b where lower(b.Title, b.Title) = ''x'''));
  AssertEquals('hql-arguments', FaultCode(FBooks, 'from TBook b where pad(b.Title, 3) = ''x'''));
  AssertEquals('hql-arguments', FaultCode(FBooks, 'from TBook b where ifnull(b.Title, ''x'', ''y'') = ''x'''));
  AssertEquals('hql-arguments', FaultCode(FBooks, 'from TBook b where power() = 1'));
  AssertEquals('hql-one-character: query, column 33: «trim» takes one character here', QueryFault('from TBook b where trim(leading ''ab'' from b.Title) = ''x'''));
  AssertEquals('hql-one-character', FaultCode(FBooks, 'from TBook b where pad(b.Title with 3 leading '''') = ''x'''));
  AssertEquals('hql-one-character', Copy(RunFault(FBooks.CreateQuery('from TBook b where trim(:sign from b.Title) = ''x''').SetText('sign', 'ab')), 0, 17));
  AssertEquals('hql-syntax: query, column 38: expected leading, trailing, found «)»', QueryFault('from TBook b where pad(b.Title with 3) = ''x'''));
  AssertEquals('hql-syntax: query, column 36: expected string, integer, int, long, int64, double, float, float64, localdate, tdate, date, localtime, '
    + 'ttime, time, localdatetime, tdatetime, datetime, found «Boolean»', QueryFault('from TBook b where cast(b.Pages as Boolean) = 1'));
  AssertEquals('', FWrong);
end;

{ The query language: the parts of a date, and the date of today. }
procedure TPasbernateTests.QueryDates;
var
  Moment: TDateTime;
  Today, After: TDate;
  Row: TOrmRow;
begin
  FWrong := '';
  SeedAuthors();
  AssertTrue(FBooks.Save(Book('Il barone', 1, 10)) > 0);
  NewUnitOfWork();
  Says('1923:3:9', 'year(b.Author.Born), month(b.Author.Born), day(b.Author.Born)');
  Says('1923:3:9', 'extract(year from b.Author.Born), extract(month from b.Author.Born), extract(day from b.Author.Born)');
  Moment := MakeDateTime(MakeDate(2027, 1, 2), MakeTime(3, 4, 5));
  SaysOf('2027:1:2:3:4:5|', FBooks.CreateQuery('select year(:at), month(:at), day(:at), hour(:at), minute(:at), second(:at) from TBook b')
    .SetDateTime('at', Moment));
  SaysOf('2027-01-02:03:04:05|', FBooks.CreateQuery('select extract(date from :at), extract(time from :at) from TBook b').SetDateTime('at', Moment));
  SaysOf('2027:3:5|', FBooks.CreateQuery('select year(:at), hour(:at), second(:at) from TBook b')
    .SetInstant('at', MakeInstantUtc(Moment.Date, Moment.Time)));
  SaysOf('3:4:5|', FBooks.CreateQuery('select hour(:at), minute(:at), second(:at) from TBook b').SetTime('at', Moment.Time));
  SaysOf('2027-01-02|', FBooks.CreateQuery('select cast(:text as Date) from TBook b').SetText('text', '2027-01-02'));
  SaysOf('03:04:05:2027-01-02:4|', FBooks.CreateQuery('select cast(:time as Time), extract(date from cast(:at as DateTime)), minute(cast(:at as DateTime)) from TBook b')
    .SetText('time', '03:04:05').SetText('at', '2027-01-02 03:04:05'));
  SaysOf('2027-01-02:03:04:05|', FBooks.CreateQuery(
    'select coalesce(:none, :day), case when b.Pages > 0 then :time else :none end from TBook b')
    .SetNull('none').SetDate('day', Moment.Date).SetTime('time', Moment.Time));
  Says('1923-03-09:1923:0', 'cast(b.Author.Born as TDate), year(cast(b.Author.Born as LocalDateTime)), hour(cast(b.Author.Born as TDateTime))');
  AssertEquals('Calvino', Writers(FAuthors.CreateQuery('from TAuthor a where year(a.Born) = 1923 and a.Born = cast(''1923-03-09'' as Date)')));
  AssertEquals('Morante, Calvino', Writers(FAuthors.CreateQuery('from TAuthor a where year(a.Born) > :year order by month(a.Born), year(a.Born)').SetInteger('year', 1906)));
  SaysOf('1900:1|1910:1|1920:1|null:1|', FAuthors.CreateQuery(
    'select year(a.Born) / 10 * 10, count(*) from TAuthor a group by year(a.Born) / 10 * 10 order by 1 nulls last'));
  { today: that of the program, in all its names; midnight can pass in the middle }
  Today := LocalNow(SystemOffset()).Date;
  Row := FBooks.CreateQuery('select local date, current_date, current date, cast(local datetime as Date), cast(current_timestamp as Date), year(local date), '
    + 'local time, hour(local datetime) - hour(local time), extract(date from local_datetime) from TBook b').FirstRow();
  After := LocalNow(SystemOffset()).Date;
  if DateEquals(Today, After) then
    AssertEquals(Today.ToString() + ' ' + Today.ToString() + ' ' + Today.ToString() + ' ' + Today.ToString() + ' ' + Today.ToString() + ' '
      + IntToStr(Today.Year) + ' 0 ' + Today.ToString(),
      Row.AsText(0) + ' ' + Row.AsText(1) + ' ' + Row.AsText(2) + ' ' + Row.AsText(3) + ' ' + Row.AsText(4) + ' ' + Row.AsText(5) + ' ' + Row.AsText(7)
      + ' ' + Row.AsText(8));
  AssertEquals(3, Int(FAuthors.CreateQuery('from TAuthor a where a.Born < local date').Count()));
  AssertEquals('Calandra', Writers(FAuthors.CreateQuery('from TAuthor a where coalesce(a.Born, local date) >= local date')));
  SaysOf('3:3|1:1|', FAuthors.CreateQuery('select count(*), count(*) from TAuthor a group by case when a.Born < local date then 1 else 2 end order by 1 desc'));
  { what is refused }
  AssertEquals('hql-type: query, column 27: year and a text do not go together', QueryFault('from TBook b where   year(b.Title) = 1'));
  AssertEquals('hql-type', FaultCode(FAuthors, 'from TAuthor a where hour(a.Born) = 1'));
  AssertEquals('hql-type', FaultCode(FAuthors, 'from TAuthor a where a.Born < local datetime'));
  AssertEquals('hql-syntax: query, column 30: expected year, month, day, hour, minute, second, date, time, found «week»',
    QueryFault('from TBook b where   extract(week from local date) = 1'));
  AssertEquals('', FWrong);
end;

procedure TPasbernateTests.QueryJoinsOnSqlite;
begin
  Open(FFolder + '/joins.sqlite');
  QueryJoins();
end;

function TPasbernateTests.FaultCode(Dao: TOrmDao; const Text: string): string;
begin
  Result := '';
  try
    Dao.CreateQuery(Text);
  except
    on E: EOrmMapping do
      Result := E.Fault;
  end;
end;

{ The query language: joins written in the query, lists, distinct, fetch. }
procedure TPasbernateTests.QueryJoins;
var
  Found: TList<TObject>;
begin
  SeedAuthors();
  AssertTrue(FBooks.Save(Book('Il barone', 1, 10)) > 0);
  AssertTrue(FBooks.Save(Book('Il visconte', 1, 20)) > 0);
  AssertTrue(FBooks.Save(Book('La storia', 2, 30)) > 0);
  AssertTrue(FBooks.Save(Book('Anonimo', 0, 5)) > 0);
  Run('insert into pb_favourites (author_id, book_id) values (2, 1)');
  Run('insert into pb_favourites (author_id, book_id) values (2, 3)');
  Run('insert into pb_favourites (author_id, book_id) values (3, 1)');
  NewUnitOfWork();
  { a list joined: one row per item, as in HQL; distinct gives each author once }
  AssertEquals('Calvino, Calvino, Morante', Writers(FAuthors.CreateQuery('select a from TAuthor a join a.Books b where b.Pages >= 10')));
  AssertEquals('Morante, Calvino', Writers(FAuthors.CreateQuery(
    'select distinct a from TAuthor a inner join a.Books as b where b.Pages >= 10 order by a.Name desc')));
  AssertEquals(3, Int(FAuthors.CreateQuery('select a from TAuthor a join a.Books b where b.Pages >= 10').Count()));
  AssertEquals(2, Int(FAuthors.CreateQuery('select distinct a from TAuthor a join a.Books b where b.Pages >= 10').Count()));
  AssertEquals('Calvino', Writers(FAuthors.CreateQuery('select distinct a from TAuthor a join a.Books b order by a.Rating').SetMax(1)));
  { a left join keeps who has nothing to join; "with" adds a condition to the join }
  AssertEquals('Buzzati, Calandra', Writers(FAuthors.CreateQuery(
    'select distinct a from TAuthor a left outer join a.Books b with b.Pages > 15 where b.id is null')));
  AssertEquals('Morante', Writers(FAuthors.CreateQuery('from TAuthor a join a.Books b with b.Pages > :least').SetInteger('least', 25)));
  { many to many, and from the joined item onward }
  AssertEquals('Morante, Buzzati', Writers(FAuthors.CreateQuery(
    'select distinct a from TAuthor a join a.Favourites f where f.Title = ''Il barone''')));
  AssertEquals('Morante', Writers(FAuthors.CreateQuery('from TAuthor a join a.Favourites f where f.Author.Name = ''Morante''')));
  AssertEquals('Morante, Morante, Buzzati', Writers(FAuthors.CreateQuery('from TAuthor a join a.Favourites f')));
  AssertEquals('Calvino, Morante, Morante, Buzzati, Calandra', Writers(FAuthors.CreateQuery('from TAuthor a left join a.Favourites f')));
  { two joins of the same list, each with its alias }
  AssertEquals('Morante', Writers(FAuthors.CreateQuery(
    'from TAuthor a join a.Favourites one join a.Favourites two where one.Title = ''Il barone'' and two.Title = ''La storia''')));
  { empty lists and their size, with no join }
  AssertEquals('Buzzati, Calandra', Writers(FAuthors.CreateQuery('from TAuthor a where a.Books is empty')));
  AssertEquals('Morante, Buzzati', Writers(FAuthors.CreateQuery('from TAuthor a where a.Favourites is not empty')));
  AssertEquals('Calvino', Writers(FAuthors.CreateQuery('from TAuthor a where size(a.Books) >= 2')));
  AssertEquals('Calvino, Morante, Buzzati, Calandra', Writers(FAuthors.CreateQuery('from TAuthor a order by size(a.Books) desc, a.Name')));
  AssertEquals('Il barone, Il visconte', Shelf(FBooks.CreateQuery('from TBook b where size(b.Author.Books) = 2')));
  { a linked object joined: inner drops the book with no author, left keeps it }
  AssertEquals('La storia', Shelf(FBooks.CreateQuery('from TBook b join b.Author a where a.Rating > 4.6')));
  AssertEquals(3, Int(FBooks.CreateQuery('from TBook b join b.Author a').Count()));
  AssertEquals(4, Int(FBooks.CreateQuery('from TBook b left join b.Author a').Count()));
  { fetch: the linked object arrives with the row, the same one for the same author }
  NewUnitOfWork();
  Found := TList<TObject>.Create();
  FBooks.CreateQuery('from TBook b left join fetch b.Author order by b.id').List(Found);
  AssertEquals(4, Found.Count);
  AssertEquals('Calvino', TBook(Found[0]).Author.Name);
  AssertTrue(TBook(Found[0]).Author = TBook(Found[1]).Author);
  AssertEquals('Morante', TBook(Found[2]).Author.Name);
  AssertTrue(TBook(Found[3]).Author = nil);
  AssertTrue(TBook(Found[0]).Author = FAuthors.Find(1));
  NewUnitOfWork();
  Found := TList<TObject>.Create();
  FBooks.CreateQuery('from TBook b join fetch b.Author where b.Author.Name = ''Calvino'' order by b.Pages desc').List(Found);
  AssertEquals(2, Found.Count);
  AssertEquals('Il visconte by Calvino', TBook(Found[0]).Title + ' by ' + TBook(Found[0]).Author.Name);
  { what is refused }
  { fetch of a list: read right after the rows, once for all; no author twice, pages are whole }
  NewUnitOfWork();
  Found := TList<TObject>.Create();
  FAuthors.CreateQuery('from TAuthor a left join fetch a.Books order by a.Name').List(Found);
  AssertEquals(4, Found.Count);
  AssertEquals('Calvino 2', TAuthor(Found[2]).Name + ' ' + IntToStr(TAuthor(Found[2]).Books.Count));
  AssertEquals('Morante 1', TAuthor(Found[3]).Name + ' ' + IntToStr(TAuthor(Found[3]).Books.Count));
  AssertTrue((TAuthor(Found[0]).Books = nil) or (TAuthor(Found[0]).Books.Count = 0));
  { asked for again, nothing is read: the list is there }
  AssertEquals(0, FAuthors.Need(Found[2], 'Books'));
  NewUnitOfWork();
  Found := TList<TObject>.Create();
  FAuthors.CreateQuery('from TAuthor a join fetch a.Books order by a.Name desc').List(Found);
  AssertEquals(2, Found.Count);
  AssertEquals('Morante 1', TAuthor(Found[0]).Name + ' ' + IntToStr(TAuthor(Found[0]).Books.Count));
  AssertEquals(2, Int(FAuthors.CreateQuery('from TAuthor a join fetch a.Books').Count()));
  NewUnitOfWork();
  Found := TList<TObject>.Create();
  FAuthors.CreateQuery('from TAuthor a join fetch a.Books order by a.Name').SetMax(1).List(Found);
  AssertEquals(1, Found.Count);
  AssertEquals('Calvino 2', TAuthor(Found[0]).Name + ' ' + IntToStr(TAuthor(Found[0]).Books.Count));
  NewUnitOfWork();
  AssertEquals(2, TAuthor(FAuthors.CreateQuery('from TAuthor a left join fetch a.Books where a.id = 1').First()).Books.Count);
  AssertEquals('hql-fetch-list', FaultCode(FAuthors, 'from TAuthor a join fetch a.Books b with b.Pages > 1'));
  { a condition on a fetched object would give a book with an author as a book without }
  AssertEquals('hql-fetch-with', FaultCode(FBooks, 'from TBook b left join fetch b.Author a with a.Rating > 4.6'));
  AssertEquals('hql-fetch-with: query, column 30: «join fetch» of «Author» takes no condition: it would leave empty a link that is there '
    + '(write it in «where»)', QueryFault('from TBook b left join fetch b.Author a on a.Rating > 4.6'));
  { on, the word of JPQL, is the same as with }
  AssertEquals('Buzzati, Calandra', Writers(FAuthors.CreateQuery(
    'select distinct a from TAuthor a left outer join a.Books b on b.Pages > 15 where b.id is null')));
  AssertEquals('Morante', Writers(FAuthors.CreateQuery('from TAuthor a join a.Books b on (b.Pages > :least)').SetInteger('least', 25)));
  AssertEquals(1, Int(FAuthors.CreateQuery('from TAuthor a join a.Books on a.id = 2').Count()));
  { an alias can still be called on: what follows tells which one it is }
  AssertEquals('La storia', Shelf(FBooks.CreateQuery('from TBook b join b.Author on where on.Rating > 4.6')));
  AssertEquals('La storia', Shelf(FBooks.CreateQuery('from TBook b join b.Author on on on.Rating > 4.6')));
  AssertEquals('La storia', Shelf(FBooks.CreateQuery('from TBook b join b.Author as on with on.Rating > 4.6')));
  AssertEquals('Il visconte, La storia', Shelf(FBooks.CreateQuery('from TBook on join on.Author a on on.Pages > 15')));
  AssertEquals('hql-syntax', FaultCode(FBooks, 'from TBook b join b.Author a on'));
  AssertEquals('hql-fetch-list', FaultCode(FBooks, 'from TBook b join fetch b.Author w join fetch w.Books'));
  AssertEquals('hql-alias-twice', FaultCode(FAuthors, 'from TAuthor a join a.Books a'));
  AssertEquals('hql-join-value', FaultCode(FBooks, 'from TBook b join b.Title t'));
  AssertEquals('hql-no-property', FaultCode(FBooks, 'from TBook b join b.Writer w'));
  AssertEquals('hql-no-property', FaultCode(FBooks, 'select x from TBook b'));
  AssertEquals(0, Int(FAuthors.CreateQuery('from TAuthor a join a.Books b with b.Author.Name = ''x''').Count()));
  AssertEquals('hql-not-list', FaultCode(FBooks, 'from TBook b where b.Author is empty'));
  AssertEquals('hql-through-list', FaultCode(FAuthors, 'from TAuthor a where a.Books.Title = ''x'''));
  AssertEquals('hql-syntax', FaultCode(FAuthors, 'from TAuthor a join where a.id = 1'));
end;

procedure TPasbernateTests.QueryObjectsOnSqlite;
begin
  Open(FFolder + '/objects.sqlite');
  QueryObjects();
end;

procedure TPasbernateTests.QueryClassesOnSqlite;
begin
  Open(FFolder + '/classes.sqlite');
  QueryClasses();
end;

procedure TPasbernateTests.QueryRightJoinsOnSqlite;
begin
  Open(FFolder + '/rightjoins.sqlite');
  QueryRightJoins();
end;

function TPasbernateTests.Mixed(Query: TOrmHql): string;
var
  Found: TList<TOrmRow>;
  Index, Inner: Int;
  Cell: TObject;
begin
  Found := TList<TOrmRow>.Create();
  Query.Rows(Found);
  Result := '';
  for Index := 0 to Found.Count - 1 do
  begin
    for Inner := 0 to Found[Index].Count() - 1 do
    begin
      if Inner > 0 then
        Result := Result + ':';
      if Found[Index].Cells[Inner].IsObject then
      begin
        Cell := Found[Index].AsObject(Inner);
        if Cell = nil then
          Result := Result + 'nil'
        else if Cell is TAuthor then
          Result := Result + TAuthor(Cell).Name
        else
          Result := Result + TBook(Cell).Title;
      end
      else if Found[Index].IsNull(Inner) then
        Result := Result + 'null'
      else
        Result := Result + Found[Index].AsText(Inner);
    end;
    Result := Result + '|';
  end;
end;

{ The query language: objects among what is selected. }
procedure TPasbernateTests.QueryObjects;
var
  Found: TList<TObject>;
  Rows: TList<TOrmRow>;
  Row: TOrmRow;
  Calvino: TAuthor;
  Query: TOrmHql;
  Message: string;
begin
  SeedAuthors();
  AssertTrue(FBooks.Save(Book('Il barone', 1, 10)) > 0);
  AssertTrue(FBooks.Save(Book('Il visconte', 1, 20)) > 0);
  AssertTrue(FBooks.Save(Book('La storia', 2, 30)) > 0);
  AssertTrue(FBooks.Save(Book('Anonimo', 0, 5)) > 0);
  Run('insert into pb_favourites (author_id, book_id) values (2, 1)');
  Run('insert into pb_favourites (author_id, book_id) values (2, 3)');
  Run('insert into pb_favourites (author_id, book_id) values (3, 1)');
  NewUnitOfWork();
  { several objects in a row, with values beside them; a link that leads nowhere gives no row, in a left join nil }
  AssertEquals('Il barone:Calvino:10|Il visconte:Calvino:20|La storia:Morante:30|', Mixed(FBooks.CreateQuery(
    'select b, b.Author, b.Pages from TBook b order by b.id')));
  AssertEquals('Il barone:Calvino:10|Il visconte:Calvino:20|La storia:Morante:30|Anonimo:nil:5|', Mixed(FBooks.CreateQuery(
    'select b, a, b.Pages from TBook b left join b.Author a order by b.id')));
  AssertEquals('Calvino:Il visconte|Morante:La storia|', Mixed(FAuthors.CreateQuery(
    'select a, b from TAuthor a join a.Books b where b.Pages >= 20 order by a.Name')));
  { they are the objects of the session: the same one for the same row, whoever reads it }
  NewUnitOfWork();
  Calvino := TAuthor(FAuthors.Find(1));
  Rows := TList<TOrmRow>.Create();
  FBooks.CreateQuery('select b, a as writer from TBook b left join b.Author a order by b.id').Rows(Rows);
  AssertEquals(4, Rows.Count);
  AssertTrue(Rows[0].AsObject(1) = Calvino);
  AssertTrue(Rows[1].AsObject(Rows[1].IndexOf('Writer')) = Calvino);
  AssertTrue(Rows[2].AsObject(0) = FBooks.Find(3));
  AssertTrue(Rows[3].AsObject(1) = nil);
  AssertTrue(Rows[3].IsNull(1));
  AssertEquals('1 1', Rows[0].AsText(1) + ' ' + IntToStr(Rows[0].AsInteger(1)));
  { selecting the linked object does not put it in the property: that is what fetch does }
  AssertTrue(TBook(Rows[0].AsObject(0)).Author = nil);
  { what changes in them is written; Need loads a link for all those of the same query }
  AssertEquals('Morante', TAuthor(Rows[2].AsObject(1)).Name);
  TAuthor(Rows[2].AsObject(1)).Rating := 3.5;
  AssertEquals(1, FBooks.Flush());
  AssertEquals(1, Int(Number('select count(*) from pb_authors where id = 2 and rating = 3.5')));
  AssertEquals(2, FAuthors.Need(Calvino, 'Books'));
  AssertEquals(2, Calvino.Books.Count);
  AssertEquals(1, TAuthor(Rows[2].AsObject(1)).Books.Count);
  { one object that is not of the class of the query: a list of those, one for each row }
  NewUnitOfWork();
  Found := TList<TObject>.Create();
  FBooks.CreateQuery('select b.Author from TBook b order by b.id').List(Found);
  AssertEquals('Calvino, Calvino, Morante', Names(Found));
  Found := TList<TObject>.Create();
  FBooks.CreateQuery('select a from TBook b left join b.Author a order by b.id').List(Found);
  AssertEquals(4, Found.Count);
  AssertEquals('Calvino', TAuthor(Found[0]).Name);
  AssertTrue(Found[0] = Found[1]);
  AssertTrue(Found[0] = FAuthors.Find(1));
  AssertTrue(Found[3] = nil);
  AssertEquals('Il barone, Il visconte, La storia', Shelf(FAuthors.CreateQuery('select b from TAuthor a join a.Books b')));
  AssertEquals('Il visconte, La storia', Shelf(FAuthors.CreateQuery('select b from TAuthor a join a.Books b').SetFirst(1)));
  AssertEquals('Il visconte', TBook(FAuthors.CreateQuery('select b from TAuthor a join a.Books b order by b.Title desc').SetFirst(1).First()).Title);
  AssertTrue(FAuthors.CreateQuery('select b from TAuthor a join a.Books b where b.Pages > 1000').First() = nil);
  AssertEquals('Calvino, Morante', Writers(FBooks.CreateQuery('select distinct b.Author from TBook b where b.Pages >= 10')));
  AssertEquals('Morante, Calvino', Writers(FBooks.CreateQuery(
    'select distinct b.Author from TBook b where b.Pages >= 10 order by b.Author.Name desc')));
  { two links: the author of the favourite books }
  AssertEquals('Morante:Il barone:Calvino|Morante:La storia:Morante|Buzzati:Il barone:Calvino|', Mixed(FAuthors.CreateQuery(
    'select a, f, f.Author from TAuthor a join a.Favourites f order by a.id, f.id')));
  { an object twice among the rows gets its lists once }
  NewUnitOfWork();
  Found := TList<TObject>.Create();
  FAuthors.CreateQuery('from TAuthor a join a.Favourites f order by a.Name, f.id').List(Found);
  AssertEquals('Buzzati, Morante, Morante', Names(Found));
  AssertEquals(2, FAuthors.Need(Found[0], 'Favourites'));
  AssertEquals(2, TAuthor(Found[1]).Favourites.Count);
  NewUnitOfWork();
  Found := TList<TObject>.Create();
  FBooks.CreateQuery('select b.Author from TBook b where b.Pages >= 10 order by b.Pages desc').List(Found);
  AssertEquals('Morante, Calvino, Calvino', Names(Found));
  AssertEquals(2, FAuthors.Need(Found[0], 'Books'));
  AssertEquals(2, TAuthor(Found[1]).Books.Count);
  { groups: by an object, which is all its columns }
  AssertEquals('Buzzati:0|Calandra:0|Calvino:2|Morante:1|', Mixed(FAuthors.CreateQuery(
    'select a, count(b) from TAuthor a left join a.Books b group by a order by a.Name')));
  AssertEquals('Calvino:30:Calvino|', Mixed(FAuthors.CreateQuery(
    'select a, sum(b.Pages) as pages, a.Name from TAuthor a join a.Books b group by a having count(b) > 1 order by pages')));
  AssertEquals('Calvino:2:20|Morante:1:30|', Mixed(FBooks.CreateQuery(
    'select b.Author, count(*), max(b.Pages) as longest from TBook b group by b.Author order by longest')));
  AssertEquals('nil:1:5|Calvino:2:20|Morante:1:30|', Mixed(FBooks.CreateQuery(
    'select a, count(*), max(b.Pages) as longest from TBook b left join b.Author a group by a order by longest')));
  AssertEquals('1:2|2:1|', Mixed(FBooks.CreateQuery(
    'select b.Author.id, count(b) from TBook b where b.Pages > 5 group by b.Author having b.Author <> 7 order by b.Author')));
  AssertEquals('Calvino', Writers(FAuthors.CreateQuery('select a from TAuthor a join a.Books b group by a having count(b) > 1')));
  AssertEquals('Morante, Calvino', Writers(FBooks.CreateQuery(
    'select b.Author from TBook b where b.Pages > 5 group by b.Author order by max(b.Pages) desc')));
  AssertEquals('Calvino, Morante', Writers(FAuthors.CreateQuery(
    'from TAuthor a where a.id in (select w.id from TBook b join b.Author w group by w having sum(b.Pages) >= 30)')));
  { a computed property goes with the object it belongs to, also when the rows are grouped }
  GFormula := '{alias}.pages * :factor';
  OrmMappingsChanged();
  NewUnitOfWork();
  FBooks.FormulaInteger('factor', 3);
  Row := FAuthors.CreateQuery('select b, count(f) from TAuthor f join f.Favourites b group by b order by b').FirstRow();
  AssertEquals('Il barone 30 2', TBook(Row.AsObject(0)).Title + ' ' + IntToStr(TBook(Row.AsObject(0)).Weight) + ' ' + Row.AsText(1));
  GFormula := '';
  OrmMappingsChanged();
  NewUnitOfWork();
  { ordered by an object: by its key; also by its name, by its position, with distinct }
  AssertEquals('La storia:Morante|Il barone:Calvino|Il visconte:Calvino|', Mixed(FBooks.CreateQuery(
    'select b, b.Author from TBook b where b.Pages > 5 order by b.Author desc, b')));
  AssertEquals('La storia:Morante|Il visconte:Calvino|Il barone:Calvino|', Mixed(FBooks.CreateQuery(
    'select b, b.Author as writer from TBook b where b.Pages > 5 order by writer desc, 1 desc')));
  AssertEquals('Calvino|Morante|', Mixed(FBooks.CreateQuery('select distinct b.Author from TBook b order by b.Author nulls first')));
  AssertEquals('nil|Calvino|Morante|', Mixed(FBooks.CreateQuery('select distinct a from TBook b left join b.Author a order by a nulls first')));
  AssertEquals('Anonimo, La storia, Il barone, Il visconte', Shelf(FBooks.CreateQuery('from TBook b order by b.Author desc nulls first')));
  { counted: the objects with that link, each once }
  AssertEquals('3:2:4|', Table(FBooks.CreateQuery('select count(b.Author), count(distinct b.Author), count(b) from TBook b')));
  { Count says how many List, or Rows, would give }
  AssertEquals(3, Int(FBooks.CreateQuery('select b, b.Author from TBook b').Count()));
  AssertEquals(3, Int(FBooks.CreateQuery('select b.Author from TBook b').Count()));
  AssertEquals(2, Int(FBooks.CreateQuery('select distinct b.Author from TBook b').Count()));
  AssertEquals(4, Int(FBooks.CreateQuery('select b, a from TBook b left join b.Author a').Count()));
  AssertEquals(3, Int(FBooks.CreateQuery('select distinct a from TBook b left join b.Author a').Count()));
  AssertEquals(2, Int(FBooks.CreateQuery('select b.Author, count(*) from TBook b where b.Pages > :none group by b.Author order by 2')
    .SetInteger('none', 0).Count()));
  AssertEquals(1, Int(FAuthors.CreateQuery('select a from TAuthor a join a.Books b group by a having count(b) > 1').Count()));
  AssertEquals(2, Int(FAuthors.CreateQuery('select a.Name, a from TAuthor a where a.Rating > 4.2').SetMax(1).Count())
    + Int(Number('select count(*) from pb_authors where rating = 3.5')));
  { an object waiting to be deleted is not found: its row goes, or it is nil where there could be none }
  Query := FBooks.CreateQuery('select b, a from TBook b left join b.Author a order by b.id');
  FBooks.Remove(FBooks.Find(1));
  FAuthors.Remove(FAuthors.Find(2));
  AssertEquals('Il visconte:Calvino|La storia:nil|Anonimo:nil|', Mixed(Query));
  NewUnitOfWork();
  { a text key; a city with no country }
  FCountries.Save(Country('IT', 'Italia', 'home'));
  AssertTrue(FCities.Save(City('Roma', 'IT')) > 0);
  AssertTrue(FCities.Save(City('Atlantide', '')) > 0);
  Rows := TList<TOrmRow>.Create();
  FCities.CreateQuery('select c, n, count(*) from TCity c left join c.Country n group by c, n order by c').Rows(Rows);
  AssertEquals('Roma Italia IT', TCity(Rows[0].AsObject(0)).Name + ' ' + TCountry(Rows[0].AsObject(1)).Name + ' ' + Rows[0].AsText(1));
  AssertTrue(Rows[1].AsObject(1) = nil);
  { what is refused }
  Message := '';
  try
    Rows[0].AsObject(2);
  except
    on E: EOrmMapping do
      Message := E.Fault + ': ' + E.Message;
  end;
  AssertEquals('hql-row-object: the value 2 of the row is not an object', Message);
  Message := '';
  try
    FBooks.CreateQuery('select b, b.Author from TBook b').List(Found);
  except
    on E: EOrmMapping do
      Message := E.Fault;
  end;
  AssertEquals('hql-not-entities', Message);
  AssertEquals('hql-fetch-select: query, column 41: «join fetch» is for a query that gives the objects of its class: here «select» chooses others',
    QueryFault('select b.Author from TBook b join fetch b.Author'));
  AssertEquals('hql-entity-path', FaultCode(FBooks, 'select max(b.Author) from TBook b'));
  AssertEquals('hql-through-list', FaultCode(FAuthors, 'select a.Books from TAuthor a'));
  GCityDatabase := 'other';
  OrmMappingsChanged();
  AssertEquals('hql-class-database', FaultCode(FCountries, 'select t from TCountry n join TCity t on t.CountryCode = n.Code'));
  GCityDatabase := 'main';
  OrmMappingsChanged();
end;

{ The query language: several classes in one query, with no link between them. }
procedure TPasbernateTests.QueryClasses;
begin
  SeedAuthors();
  AssertTrue(FBooks.Save(Book('Il barone', 1, 10)) > 0);
  AssertTrue(FBooks.Save(Book('Il visconte', 1, 20)) > 0);
  AssertTrue(FBooks.Save(Book('La storia', 2, 30)) > 0);
  AssertTrue(FBooks.Save(Book('Anonimo', 0, 5)) > 0);
  NewUnitOfWork();
  { a comma, or cross join: every row with every row }
  AssertEquals(16, Int(FBooks.CreateQuery('select b, a from TBook b, TAuthor a').Count()));
  AssertEquals(16, Int(FBooks.CreateQuery('select b, a from TBook b cross join TAuthor as a').Count()));
  AssertEquals('Il barone:Calvino|Il visconte:Calvino|La storia:Morante|', Mixed(FBooks.CreateQuery(
    'select b, a from TBook b, TAuthor a where b.Author = a order by b.id')));
  { with no select, the objects of the class of the query }
  AssertEquals('Il visconte, La storia', Shelf(FBooks.CreateQuery(
    'from TBook b cross join TAuthor a where b.Author = a and b.Pages >= :least').SetInteger('least', 20)));
  AssertEquals('Calvino, Morante', Writers(FBooks.CreateQuery('select distinct a from TBook b, TAuthor a where b.AuthorId = a.id')));
  { the same class twice }
  AssertEquals('Il barone:Il visconte|', Mixed(FBooks.CreateQuery(
    'select one, two from TBook one, TBook two where one.Author = two.Author and one.Pages < two.Pages')));
  { joins after each of them: those of the first class still see it }
  AssertEquals('Calvino:Il visconte:La storia|', Mixed(FAuthors.CreateQuery(
    'select a, b, other from TAuthor a join a.Books b, TBook other left join other.Author w left join a.Favourites f '
    + 'where b.Pages = 20 and other.Pages = 30 and w.Name = ''Morante''')));
  { a class joined on a condition }
  AssertEquals('Calvino:Il visconte|Morante:La storia|', Mixed(FAuthors.CreateQuery(
    'select a, b from TAuthor a join TBook b on b.Author = a and b.Pages > 15 order by a.Name')));
  AssertEquals('Buzzati:nil|Calandra:nil|Calvino:Il visconte|Morante:La storia|', Mixed(FAuthors.CreateQuery(
    'select a, b from TAuthor a left join TBook b with b.AuthorId = a.id and b.Pages > :least order by a.Name').SetInteger('least', 15)));
  AssertEquals('Calvino:2|Morante:1|', Mixed(FAuthors.CreateQuery(
    'select a, count(b) from TAuthor a join TBook b on b.Author = a group by a order by 2 desc')));
  { two classes on the same table: each with its own filter, wherever it is }
  AssertEquals('Il barone:Il visconte|Il barone:La storia|', Mixed(FBooks.CreateQuery(
    'select b, l from TBook b, TLongBook l where b.Pages = 10 order by l.Pages')));
  AssertEquals('Il visconte:Il visconte|La storia:La storia|', Mixed(FBooks.CreateQuery(
    'select b, l from TBook b join TLongBook l on l = b order by b.id')));
  AssertEquals('Il barone:nil|Il visconte:Il visconte|La storia:La storia|Anonimo:nil|', Mixed(FBooks.CreateQuery(
    'select b, l from TBook b left join TLongBook l on l.id = b.id order by b.id')));
  AssertEquals(2, Int(FBooks.CreateQuery('from TBook b cross join TLongBook l where b = l').Count()));
  AssertTrue(FBooks.CreateQuery('select l from TBook b join TLongBook l on l.id = b.id').First() is TLongBook);
  { in a subquery }
  AssertEquals('Calvino', Writers(FAuthors.CreateQuery(
    'from TAuthor a where exists (from TBook one, TBook two where one.Author = a and two.Author = a and one.Pages < two.Pages)')));
  AssertEquals('Calvino, Morante', Writers(FAuthors.CreateQuery(
    'from TAuthor a where a.id in (select w.id from TBook b join TAuthor w on b.Author = w where b.Pages >= 20) order by a.Name')));
  { a name with no alias: the one class that has it }
  AssertEquals('Calvino:Il visconte|Morante:La storia|', Mixed(FAuthors.CreateQuery(
    'select a, b from TAuthor a, TBook b where AuthorId = a.id and Pages >= 20 order by Title')));
  AssertEquals('La storia', Shelf(FBooks.CreateQuery('from TBook join Author where Rating > 4.6')));
  AssertEquals('Calvino', Writers(FAuthors.CreateQuery('from TAuthor join Books where Title = ''Il barone''')));
  AssertEquals('Il visconte, La storia', Shelf(FBooks.CreateQuery(
    'from TBook b where exists (from TAuthor a where a.id = AuthorId and Pages > 15)')));
  { a class and its links: what the class has is its own, whatever a joined one has }
  AssertEquals(2, Int(FAuthors.CreateQuery('from TAuthor a join a.Books b where id = 1').Count()));
  AssertEquals('hql-ambiguous: query, column 36: «id» is a property of more than one class of the query (TBook, TAuthor): write its alias in front',
    QueryFault('from TBook b, TAuthor a where a.id=id'));
  { a path through a link joined with a condition is still the whole link }
  AssertEquals('Il barone:nil:Calvino|Il visconte:nil:Calvino|La storia:Morante:Morante|', Mixed(FBooks.CreateQuery(
    'select b, a, b.Author from TBook b left join b.Author a with a.Rating > 4.6 order by b.id')));
  { «cross» is a name unless «join» follows }
  AssertEquals('La storia', Shelf(FBooks.CreateQuery('from TBook cross where cross.Pages = 30')));
  { what is refused }
  AssertEquals('hql-join-on: query, column 19: a join with the class «TAuthor» needs a condition («on …»), or «cross join»',
    QueryFault('from TBook b join TAuthor a'));
  AssertEquals('hql-unknown-class', FaultCode(FBooks, 'from TBook b, TNobody n'));
  AssertEquals('hql-alias-twice', FaultCode(FBooks, 'from TBook b, TAuthor b'));
  AssertEquals('hql-fetch-parent', FaultCode(FBooks, 'from TBook b join fetch TAuthor a on a.id = 1'));
  AssertEquals('hql-syntax', FaultCode(FBooks, 'from TBook b cross join TAuthor a on a.id = 1'));
  AssertEquals('hql-syntax', FaultCode(FBooks, 'from TBook b, where b.id = 1'));
  AssertEquals('hql-wrong-class', FaultCode(FBooks, 'from TAuthor a, TBook b'));
  AssertEquals(3, Int(FBooks.CreateQuery('from TBook b join TAuthor a on b.Author.Name = a.Name').Count()));
  GCityDatabase := 'other';
  OrmMappingsChanged();
  AssertEquals('hql-class-database: query, column 15: the class «TCity» is not in the database of the class TBook: a query reads one database',
    QueryFault('from TBook b, TCity c'));
  GCityDatabase := 'main';
  OrmMappingsChanged();
end;

{ The query language: right join. }
procedure TPasbernateTests.QueryRightJoins;
var
  Found: TList<TObject>;
begin
  SeedAuthors();
  AssertTrue(FBooks.Save(Book('Il barone', 1, 10)) > 0);
  AssertTrue(FBooks.Save(Book('Il visconte', 1, 20)) > 0);
  AssertTrue(FBooks.Save(Book('La storia', 2, 30)) > 0);
  AssertTrue(FBooks.Save(Book('Anonimo', 0, 5)) > 0);
  Run('insert into pb_favourites (author_id, book_id) values (2, 1)');
  Run('insert into pb_favourites (author_id, book_id) values (2, 3)');
  Run('insert into pb_favourites (author_id, book_id) values (99, 1)');
  Run('insert into pb_favourites (author_id, book_id) values (99, 4)');
  NewUnitOfWork();
  { a linked object, a list, many to many (two of its rows lead to no author), a class }
  AssertEquals('nil:Buzzati|nil:Calandra|Il barone:Calvino|Il visconte:Calvino|La storia:Morante|', Mixed(FBooks.CreateQuery(
    'select b, a from TBook b right join b.Author a order by a.Name, b.id')));
  AssertEquals('Calvino:Il barone|Calvino:Il visconte|Morante:La storia|nil:Anonimo|', Mixed(FAuthors.CreateQuery(
    'select a, b from TAuthor a right outer join a.Books b order by b.id')));
  AssertEquals('Morante:Il barone|nil:Il visconte|Morante:La storia|nil:Anonimo|', Mixed(FAuthors.CreateQuery(
    'select a, f from TAuthor a right join a.Favourites f order by f.id')));
  AssertEquals('nil:Buzzati|nil:Calandra|nil:Calvino|La storia:Morante|', Mixed(FBooks.CreateQuery(
    'select b, a from TBook b right join TAuthor a on b.Author = a and b.Pages > 25 order by a.Name')));
  { the objects of the class of the query, nil where there is none; a path from nothing leads nowhere }
  Found := TList<TObject>.Create();
  FBooks.CreateQuery('from TBook b right join b.Author a order by a.Name, b.id').List(Found);
  AssertEquals(5, Found.Count);
  AssertTrue(Found[0] = nil);
  AssertEquals('Il barone', TBook(Found[2]).Title);
  AssertEquals(5, Int(FBooks.CreateQuery('from TBook b right join b.Author a').Count()));
  AssertEquals(4, Int(FBooks.CreateQuery('select distinct b from TBook b right join b.Author a').Count()));
  AssertEquals('', Mixed(FBooks.CreateQuery(
    'select b.Author, a from TBook b right join b.Author a where b.id is null order by a.Name')));
  AssertEquals('nil:Buzzati|nil:Calandra|', Mixed(FBooks.CreateQuery(
    'select w, a from TBook b right join b.Author a left join b.Author w where b.id is null order by a.Name')));
  { the filter of the class of the query decides what there is to join, and drops no row of the other }
  AssertEquals('nil:Il barone|Il visconte:Il visconte|La storia:La storia|nil:Anonimo|', Mixed(
    TOrmSession.Create(FDatabase).CreateQuery('select l, b from TLongBook l right join TBook b on l.id = b.id order by b.id')));
  AssertEquals('Il visconte:Il visconte|La storia:La storia|', Mixed(FBooks.CreateQuery(
    'select b, l from TBook b right join TLongBook l on l.id = b.id order by l.id')));
  { in a subquery, with a filter: the long books are two, the others go with nothing }
  AssertEquals('Il barone, Anonimo', Shelf(FBooks.CreateQuery(
    'from TBook x where x.id in (select b.id from TLongBook l right join TBook b on l.id = b.id where l.id is null)')));
  { what is refused }
  AssertEquals('hql-fetch-right', FaultCode(FBooks, 'from TBook b right join fetch b.Author'));
  AssertEquals('hql-right-root', FaultCode(FBooks, 'from TBook b, TAuthor a right join a.Favourites f'));
  AssertEquals('hql-syntax', FaultCode(FBooks, 'from TBook b full join b.Author a'));
end;

{ The books as the database has them: title, pages, author. }
function TPasbernateTests.BooksNow: string;
begin
  Result := Table(FBooks.CreateQuery('select b.Title, b.Pages, b.AuthorId from TBook b order by b.id'));
end;

function TPasbernateTests.Changed(const Text: string): Int;
begin
  Result := FBooks.CreateQuery(Text).Execute();
end;

function TPasbernateTests.ExecuteFault(Query: TOrmHql): string;
begin
  Result := '';
  try
    Query.Execute();
  except
    on E: EOrmMapping do
      Result := E.Fault + ': ' + E.Message;
  end;
end;

{ Four authors and five books for the tests of "update" and "delete". }
procedure TPasbernateTests.SeedBooks;
begin
  SeedAuthors();
  AssertTrue(FBooks.Save(Book('Il barone', 1, 10)) > 0);
  AssertTrue(FBooks.Save(Book('Il visconte', 1, 20)) > 0);
  AssertTrue(FBooks.Save(Book('La storia', 2, 30)) > 0);
  AssertTrue(FBooks.Save(Book('Il deserto', 3, 40)) > 0);
  AssertTrue(FBooks.Save(Book('Anonimo', 0, 5)) > 0);
  NewUnitOfWork();
end;

procedure TPasbernateTests.BulkUpdateOnSqlite;
begin
  Open(FFolder + '/bulkupdate.sqlite');
  BulkUpdate();
end;

procedure TPasbernateTests.BulkUpdate;
begin
  SeedBooks();
  { values, parameters, what the row has; a path with dots; the alias is not needed }
  AssertEquals(2, FBooks.CreateQuery('update TBook b set b.Pages = b.Pages + :more, b.Title = upper(b.Title) where b.Author.Name = :name')
    .SetInteger('more', 1).SetText('name', 'Calvino').Execute());
  AssertEquals('IL BARONE:11:1|IL VISCONTE:21:1|La storia:30:2|Il deserto:40:3|Anonimo:5:0|', BooksNow());
  AssertEquals(1, Changed('UPDATE TBook /* one */ SET Title = ''Il barone'' WHERE id = 1'));
  AssertEquals(1, Changed('update TBook as b set Title = ''Il visconte'', Pages = 20 where b.id in (2, 77)'));
  AssertEquals(1, FBooks.CreateQuery('update TBook set Pages = 10 where id in :ids').SetIntegers('ids', Ints([1, 50])).Execute());
  AssertEquals(0, FBooks.CreateQuery('update TBook set Pages = 11 where id in :ids').SetIntegers('ids', TList<Int>.Create()).Execute());
  { an alias called like a word of the language }
  AssertEquals(1, Changed('update TBook as set set set.Pages = 6 where set.id = 5'));
  AssertEquals(1, Changed('update TBook versioned set versioned.Pages = 5 where versioned.id = 5'));
  AssertEquals('Il barone:10:1|Il visconte:20:1|La storia:30:2|Il deserto:40:3|Anonimo:5:0|', BooksNow());
  { a case, a function, a cast }
  AssertEquals(5, Changed('update TBook b set b.Pages = case when b.Pages > 25 then b.Pages * 2 when b.AuthorId = 1 then 1 else 7 end'));
  AssertEquals('Il barone:1:1|Il visconte:1:1|La storia:60:2|Il deserto:80:3|Anonimo:7:0|', BooksNow());
  AssertEquals(1, Changed('update TBook b set b.Pages = cast(b.Pages * 0.5 as Integer), b.Title = b.Title || '' ('' || str(b.Pages) || '')'' where b.id = 3'));
  AssertEquals('Il barone:1:1|Il visconte:1:1|La storia (60):30:2|Il deserto:80:3|Anonimo:7:0|', BooksNow());
  { all the values are those of before: an exchange, and a value that another assignment changes }
  Run('update pb_books set pages = id * 10, title = ''t''');
  AssertEquals(4, Changed('update TBook b set b.Pages = b.AuthorId, b.AuthorId = b.Pages where b.id < 5'));
  AssertEquals('t:1:10|t:1:20|t:2:30|t:3:40|t:50:0|', BooksNow());
  AssertEquals(4, Changed('update TBook b set b.AuthorId = b.Pages, b.Pages = b.AuthorId + b.Pages where b.id < 5'));
  AssertEquals('t:11:1|t:21:1|t:32:2|t:43:3|t:50:0|', BooksNow());
  { queries: on another table, on the same one (each row sees the table as it was) }
  AssertEquals(5, Changed('update TBook b set b.Title = coalesce((select a.Name from TAuthor a where a.id = b.AuthorId), ''nobody'')'));
  AssertEquals('Calvino:11:1|Calvino:21:1|Morante:32:2|Buzzati:43:3|nobody:50:0|', BooksNow());
  Run('update pb_books set pages = id, title = ''t''');
  AssertEquals(5, FBooks.CreateQuery('update TBook b set b.Pages = (select sum(x.Pages) from TBook x where x.id <= b.id), b.Title = :title')
    .SetText('title', 'u').Execute());
  AssertEquals('u:1:1|u:3:1|u:6:2|u:10:3|u:15:0|', BooksNow());
  AssertEquals(1, Changed('update TBook b set b.Title = ''longest'' where b.Pages = (select max(x.Pages) from TBook x)'));
  AssertEquals(4, Changed('update TBook b set b.Title = ''other'' where not exists (select x.id from TBook x where x.Title = ''other'') and b.Title <> ''longest'''));
  AssertEquals(2, Changed('update TBook b set b.Pages = b.Pages * 2 where b.AuthorId in (select x.AuthorId from TBook x group by x.AuthorId having count(*) > 1)'));
  AssertEquals('other:2:1|other:6:1|other:6:2|other:10:3|longest:15:0|', BooksNow());
  { a path with dots on the right, in an expression, in a subquery; the book with no author is not changed }
  AssertEquals(4, Changed('update TBook b set b.Title = b.Author.Name || ''!'''));
  AssertEquals('Calvino!:2:1|Calvino!:6:1|Morante!:6:2|Buzzati!:10:3|longest:15:0|', BooksNow());
  AssertEquals(0, Changed('update TBook b set b.Title = ''Anonimo'' where b.Author.Name is null'));
  AssertEquals(1, Changed('update TBook b set b.Title = ''Anonimo'' where not exists (from TAuthor a where b.Author = a)'));
  AssertEquals(1, Changed('update TBook b set b.Pages = 1 where exists (select a.id from TAuthor a where a.Name = b.Author.Name and a.Name like ''Mor%'')'));
  { the lists: of the class, of a linked object }
  AssertEquals(1, FAuthors.CreateQuery('update TAuthor a set a.Note = ''no books'' where a.Books is empty').Execute());
  AssertEquals(1, FAuthors.CreateQuery('update TAuthor a set a.Note = ''many'' where size(a.Books) > 1').Execute());
  AssertEquals('Buzzati:null|Calandra:no books|Calvino:many|Morante:null|',
    Table(FAuthors.CreateQuery('select a.Name, a.Note from TAuthor a order by a.Name')));
  AssertEquals(2, Changed('update TBook b set b.Pages = 100 where size(b.Author.Books) = 2'));
  Run('insert into pb_favourites (author_id, book_id) values (3, 1)');
  AssertEquals(1, Changed('update TBook b set b.Pages = 200 where b.Author.Favourites is not empty'));
  AssertEquals('Calvino!:100:1|Calvino!:100:1|Morante!:1:2|Buzzati!:200:3|Anonimo:15:0|', BooksNow());
  AssertEquals(4, Changed('update TBook b set b.Title = trim(b.Title) || ''?'' where b member of b.Author.Books'));
  AssertEquals(1, Changed('update TBook b set b.Title = trim(b.Title) || ''?'' where b.Pages >= all (select x.Pages from TBook x)'));
  AssertEquals('Calvino!?:100:1|Calvino!?:100:1|Morante!?:1:2|Buzzati!??:200:3|Anonimo:15:0|', BooksNow());
  AssertEquals(1, Changed('update TBook b set b.Title = ''Buzzati!?'' where b.id = 4'));
  AssertEquals(4, Changed('update TBook b set b.Title = replace(b.Title, ''?'', '''') where b.Title like ''%?'''));
  { a path with dots before "in", "all", "between", "like", and one that is a list of two steps }
  AssertEquals(2, Changed('update TBook b set b.Title = b.Title || ''.'' where b.Author.Name in (select a.Name from TAuthor a where a.id = 1)'));
  AssertEquals(1, Changed('update TBook b set b.Title = b.Title || ''.'' where b.Author.Name >= all (select a.Name from TAuthor a where a.id < 4)'));
  AssertEquals(1, Changed('update TBook b set b.Title = b.Title || ''.'' where b.Author.Name between ''Ba'' and ''Bz'' and b.Author.Name like ''Buz%'''));
  AssertEquals(1, Changed('update TBook b set b.Title = b.Title || ''.'' where b.id member of b.Author.Favourites or b.id = 5'));
  AssertEquals('Calvino!.:100:1|Calvino!.:100:1|Morante!.:1:2|Buzzati!.:200:3|Anonimo.:15:0|', BooksNow());
  AssertEquals(5, Changed('update TBook b set b.Title = replace(b.Title, ''.'', '''')'));
  { a linked object is set by its key, or to nothing }
  AssertEquals(1, FBooks.CreateQuery('update TBook b set b.Author = :who where b.id = 5').SetInteger('who', 2).Execute());
  AssertEquals(1, Changed('update TBook b set b.Author = null, b.Title = null where b.id = 1'));
  AssertEquals(1, FBooks.CreateQuery('update TBook b set b.Author = (select a from TAuthor a where a.Name = ''Morante''), b.Pages = :none where b.id = 2')
    .SetNull('none').Execute());
  AssertEquals('null:100:null|Calvino!:null:2|Morante!:1:2|Buzzati!:200:3|Anonimo:15:2|', BooksNow());
  { a decimal number, a date, a Boolean }
  AssertEquals(1, FAuthors.CreateQuery('update TAuthor a set a.Rating = a.Rating + 0.5, a.Born = :born, a.Active = false where a.Name = ''Buzzati''')
    .SetDate('born', MakeDate(1906, 10, 16)).Execute());
  AssertEquals(1, FAuthors.CreateQuery('update TAuthor a set a.Rating = 3, a.Active = :active where a.Name = ''Calvino''').SetBoolean('active', False).Execute());
  AssertEquals(1, Int(FAuthors.CreateQuery('from TAuthor a where a.Rating > 4.59 and a.Rating < 4.61 and a.Born = :born and not a.Active')
    .SetDate('born', MakeDate(1906, 10, 16)).Count()));
  AssertEquals(2, Int(Number('select count(*) from pb_authors where active = 0')));
end;

procedure TPasbernateTests.BulkDeleteOnSqlite;
begin
  Open(FFolder + '/bulkdelete.sqlite');
  BulkDelete();
end;

procedure TPasbernateTests.BulkDelete;
begin
  SeedBooks();
  Run('insert into pb_favourites (author_id, book_id) values (1, 4)');
  AssertEquals(1, Changed('delete from TBook b where b.Author.Name = ''Morante'''));
  AssertEquals(1, FBooks.CreateQuery('delete TBook where Pages = :pages').SetInteger('pages', 5).Execute());
  AssertEquals(0, Changed('delete TBook as b where b.id = 77'));
  { the rows of the same table decide, as they were before }
  AssertEquals(2, Changed('delete from TBook b where exists (select x.id from TBook x where x.id < b.id)'));
  AssertEquals('Il barone:10:1|', BooksNow());
  { the rows in the middle of a many-to-many link are not touched }
  AssertEquals(1, Int(Number('select count(*) from pb_favourites')));
  AssertEquals(1, FAuthors.CreateQuery('delete TAuthor a where a.Books is not empty').Execute());
  AssertEquals(1, Int(Number('select count(*) from pb_books')));
  AssertEquals(1, Changed('delete from TBook'));
  AssertEquals(0, Changed('delete TBook b'));
  AssertEquals('', BooksNow());
  { a class whose key is a text }
  FCountries.Save(Country('IT', 'Italia', 'EU'));
  FCountries.Save(Country('FR', 'Francia', 'EU'));
  FCities.Save(City('Roma', 'IT'));
  AssertEquals(1, FCities.CreateQuery('update TCity c set c.Country = :code where c.Country.Name = ''Italia''').SetText('code', 'FR').Execute());
  AssertEquals(1, FCountries.CreateQuery('delete from TCountry c where c.Cities is empty').Execute());
  AssertEquals(1, Int(Number('select count(*) from pb_countries where code = ''FR''')));
end;

procedure TPasbernateTests.BulkRulesOnSqlite;
begin
  Open(FFolder + '/bulkrules.sqlite');
  BulkRules();
end;

{ The fixed filter, the version, what is computed, what is only read, the key, Booleans kept as texts. }
procedure TPasbernateTests.BulkRules;
var
  Long: TOrmSession;
  Wanted: Int;
begin
  SeedBooks();
  { rows the class does not see are not touched }
  Long := TOrmSession.Create(FDatabase);
  AssertEquals(3, Long.CreateQuery('update TLongBook b set b.Title = ''long''').Execute());
  AssertEquals(1, Long.CreateQuery('delete from TLongBook where id = 4 or id = 1').Execute());
  AssertEquals('Il barone:10:1|long:20:1|long:30:2|Anonimo:5:0|', BooksNow());
  AssertEquals(2, FAuthors.CreateQuery('update TAuthor a set a.Note = ''x'' where a.id in (select l.AuthorId from TLongBook l)').Execute());
  GVersion := 'Pages';
  OrmMappingsChanged();
  NewUnitOfWork();
  { the version goes up if it is asked, and only then }
  AssertEquals(1, Changed('update TBook b set b.Title = ''v'' where b.id = 1'));
  AssertEquals(2, Changed('update versioned TBook b set b.Title = ''w'' where b.Author.Name = ''Calvino'''));
  AssertEquals(1, Changed('update versioned TBook set Title = concat(''p'', str(Pages)) where id = 5'));
  AssertEquals('w:11:1|w:21:1|long:30:2|p5:6:0|', BooksNow());
  AssertEquals('hql-set-twice: query, column 30: «Pages» is set more than once', QueryFault('update versioned TBook b set b.Pages = 1'));
  GVersion := '';
  OrmMappingsChanged();
  NewUnitOfWork();
  AssertEquals('hql-no-version: query, column 18: «update versioned»: the class TBook has no version', QueryFault('update versioned TBook b set b.Pages = 1'));
  { what is computed can be read and not written }
  GFormula := '{alias}.pages * 2';
  OrmMappingsChanged();
  NewUnitOfWork();
  AssertEquals('hql-set-computed: query, column 20: «b.Weight» is computed (Formula): it cannot be written',
    QueryFault('update TBook b set b.Weight = 1'));
  AssertEquals(1, Changed('update TBook b set b.Pages = b.Weight + 1 where b.Weight = 22'));
  { a formula that reads the same table }
  GFormula := '(select count(*) from pb_books other where other.author_id = {alias}.author_id)';
  OrmMappingsChanged();
  NewUnitOfWork();
  AssertEquals(4, Changed('update TBook b set b.AuthorId = b.Weight'));
  AssertEquals('w:23:2|w:21:2|long:30:1|p5:6:1|', BooksNow());
  GFormula := '';
  GReadOnly := True;
  OrmMappingsChanged();
  NewUnitOfWork();
  AssertEquals('read-only-class: TBook is read-only: update is refused', QueryFault('update TBook b set b.Pages = 1'));
  AssertEquals('read-only-class: TBook is read-only: delete is refused', QueryFault('delete TBook'));
  GReadOnly := False;
  OrmMappingsChanged();
  NewUnitOfWork();
  { empty is not nothing: what is written is what the query says, as in its conditions }
  AssertEquals(1, FAuthors.CreateQuery('update TAuthor set Note = '''' where id = 1').Execute());
  AssertEquals(1, Int(Number('select count(*) from pb_authors where note = ''''')));
  { a Boolean kept as one of two texts }
  Run('update pb_authors set note = ''yes'', active = 0');
  Run('update pb_authors set note = null where id = 4');
  GTrueText := 'yes';
  GFalseText := 'no';
  OrmMappingsChanged();
  NewUnitOfWork();
  AssertEquals(1, FAuthors.CreateQuery('update TAuthor a set a.Active = false where a.id = 1').Execute());
  AssertEquals(1, FAuthors.CreateQuery('update TAuthor a set a.Active = :active where a.id = 2').SetBoolean('active', False).Execute());
  AssertEquals(2, Int(Number('select count(*) from pb_authors where note = ''no''')));
  Wanted := 4;
  if FOnMysql then
    { the third row already has that value, and the fourth stays with none }
    Wanted := 2;
  AssertEquals(Wanted, FAuthors.CreateQuery('update TAuthor a set a.Active = case when a.id < 3 then true when a.id = 3 then true else a.Active end').Execute());
  AssertEquals(3, Int(Number('select count(*) from pb_authors where note = ''yes''')));
  AssertEquals(1, FAuthors.CreateQuery('update TAuthor a set a.Active = case when a.Name = ''Calvino'' then false else true end where a.id = 1').Execute());
  AssertEquals(1, Int(Number('select count(*) from pb_authors where note = ''no''')));
  GTrueText := '';
  GFalseText := '';
  OrmMappingsChanged();
end;

procedure TPasbernateTests.BulkSessionOnSqlite;
begin
  Open(FFolder + '/bulksession.sqlite');
  BulkSession();
end;

procedure TPasbernateTests.BulkWork;
begin
  FWorkBook.Title := 'written first';
  { the change of the object is in the table when the statement looks for it }
  AssertEquals(1, Changed('update TBook b set b.Pages = 77 where b.Title = ''written first'''));
  AssertFalse(FBooks.Contains(FWorkBook));
end;

procedure TPasbernateTests.BulkFailingWork;
begin
  AssertEquals(4, Changed('delete from TBook b where b.id > 1'));
  raise Exception.Create('stop');
end;

procedure TPasbernateTests.BulkSession;
var
  Mine, Again: TBook;
  Long: TObject;
  Owner: TAuthor;
  Everything: TOrmSession;
  Message: string;
begin
  SeedBooks();
  { the objects of the table are forgotten, by whatever class they were read; the others stay }
  Everything := TOrmSession.Create(FDatabase);
  Mine := TBook(FBooks.Require(2));
  Long := Everything.Get('TLongBook', 2);
  Owner := TAuthor(FAuthors.Require(1));
  AssertEquals(1, Changed('update TBook b set b.Title = ''new'' where b.id = 2'));
  AssertFalse(FBooks.Contains(Mine));
  AssertTrue(Everything.Get('TLongBook', 2) <> Long);
  AssertTrue(FAuthors.Contains(Owner));
  AssertEquals('Il visconte', Mine.Title);
  Again := TBook(FBooks.Require(2));
  AssertTrue(Again <> Mine);
  AssertEquals('new', Again.Title);
  { the forgotten object is not written any more }
  Mine.Title := 'never';
  AssertEquals(0, FBooks.Flush());
  { outside a transaction nothing is written unless asked: a change is not lost in silence }
  Again.Title := 'mine';
  AssertEquals('hql-change-pending: TBookDao.Execute: TBook 2 has changes that are not written yet, and the session is about to forget it: '
    + 'call Flush first, or run it in a transaction', ExecuteFault(FBooks.CreateQuery('update TBook b set b.Pages = 1')));
  AssertEquals(0, Int(Number('select count(*) from pb_books where pages = 1')));
  AssertTrue(FBooks.Contains(Again));
  { a change of another class does not matter }
  AssertEquals(1, FBooks.Flush());
  Owner.Note := 'waiting';
  AssertEquals(1, Changed('update TBook b set b.Pages = 21 where b.id = 2'));
  AssertEquals('TAuthor 1 (Note)', OrmIdentityMapOf(FDatabase).Unwritten());
  AssertEquals(1, FAuthors.Flush());
  { removed and not deleted yet }
  Again := TBook(FBooks.Require(2));
  FBooks.Remove(Again);
  AssertTrue(Pos('hql-change-pending', ExecuteFault(FBooks.CreateQuery('delete TBook where id = 5'))) = 0);
  FBooks.Clear();
  { in a transaction: what is not written yet is written before }
  FWorkBook := TBook(FBooks.Require(1));
  FDatabase.Transact('main', @BulkWork);
  AssertEquals('written first:77:1|mine:21:1|La storia:30:2|Il deserto:40:3|Anonimo:5:0|', BooksNow());
  Message := '';
  try
    FDatabase.Transact('main', @BulkFailingWork);
  except
    on E: Exception do
      Message := E.Message;
  end;
  AssertEquals('stop', Message);
  AssertEquals(5, Int(Number('select count(*) from pb_books')));
  { a statement the database refuses: nothing is forgotten }
  Mine := TBook(FBooks.Require(1));
  Owner := TAuthor(FAuthors.Require(1));
  Message := '';
  try
    FAuthors.CreateQuery('update TAuthor a set a.Name = ''same''').Execute();
  except
    on E: EOrmData do
      Message := E.Message;
  end;
  AssertTrue(Message <> '');
  AssertTrue(FAuthors.Contains(Owner));
  { a database that is being read only refuses, and says so }
  FConnection.BeginReadOnly();
  Message := '';
  try
    Changed('update TBook b set b.Pages = 1');
  except
    on E: EOrmData do
      Message := E.Message;
  end;
  FConnection.Rollback();
  AssertTrue(Message <> '');
  AssertEquals(0, Int(Number('select count(*) from pb_books where pages = 1')));
  { a list with a cascade that holds objects the statement made old: they are not written back }
  GCascade := 'all';
  GOrphans := True;
  OrmMappingsChanged();
  NewUnitOfWork();
  Owner := TAuthor(FAuthors.Require(1));
  FAuthors.LoadChildren(Owner, 'Books');
  AssertEquals(2, Owner.Books.Count);
  AssertEquals(1, Changed('update TBook b set b.Title = ''moved'', b.Author = 2 where b.id = 1'));
  AssertEquals(1, Changed('delete TBook b where b.id = 2'));
  Again := TBook(FBooks.Require(1));
  Owner.Note := 'again';
  Owner.Books.Add(Book('added', 0, 9));
  AssertEquals(2, FAuthors.Flush());
  AssertEquals('moved:77:2|La storia:30:2|Il deserto:40:3|Anonimo:5:0|added:9:1|', BooksNow());
  { a list that has changed and is not written: its owner cannot be forgotten }
  Owner.Books.Add(Book('one more', 0, 9));
  AssertTrue(Pos('hql-change-pending: TAuthorDao.Execute: TAuthor 1 ', ExecuteFault(FAuthors.CreateQuery('update TAuthor set Note = ''n'''))) = 0);
  GCascade := '';
  GOrphans := False;
  OrmMappingsChanged();
end;

procedure TPasbernateTests.BulkFaultsOnSqlite;
begin
  Open(FFolder + '/bulkfaults.sqlite');
  BulkFaults();
end;

procedure TPasbernateTests.BulkFaults;
var
  Update: string;
begin
  Update := 'update TBook b set ';
  AssertEquals('hql-set-path: query, column 20: «set b.Author.Name»: what is set is a property or a linked object of the class itself',
    QueryFault(Update + 'b.Author.Name = ''x'''));
  AssertEquals('hql-set-path: query, column 20: «set b»: what is set is a property or a linked object of the class itself', QueryFault(Update + 'b = 1'));
  AssertEquals('hql-set-path', FaultCode(FAuthors, 'update TAuthor a set a.Books = null'));
  AssertEquals('hql-set-key: query, column 20: «b.id» is the key: it cannot change', QueryFault(Update + 'b.id = 7'));
  AssertEquals('hql-set-twice: query, column 33: «Pages» is set more than once', QueryFault(Update + 'b.Pages = 1, pages = 2'));
  AssertEquals('hql-set-twice', FaultCode(FBooks, Update + 'b.Author = 1, b.AuthorId = 2'));
  AssertEquals('hql-no-property: query, column 20: the class TBook has no property «Titel»', QueryFault(Update + 'b.Titel = 1'));
  AssertEquals('hql-type: query, column 30: an integer and a text do not go together', QueryFault(Update + 'b.Pages = ''x'''));
  AssertEquals('hql-type', FaultCode(FBooks, Update + 'b.Pages = b.Title'));
  AssertEquals('hql-type: query, column 38: an integer and a number with decimals do not go together', QueryFault(Update + 'b.Pages = b.Pages * 0.5'));
  AssertEquals('hql-type', FaultCode(FBooks, Update + 'b.Pages = 0.5'));
  AssertEquals('hql-type', FaultCode(FBooks, Update + 'b.Author = b'));
  AssertEquals('hql-aggregate-where', FaultCode(FBooks, Update + 'b.Pages = max(b.Pages)'));
  AssertEquals('hql-not-value', FaultCode(FBooks, Update + 'b.Pages = (b.Pages > 1)'));
  AssertEquals('hql-wrong-class', FaultCode(FBooks, 'delete TAuthor'));
  AssertEquals('hql-syntax: query, column 19: expected «set», found «where»', QueryFault('update TBook      where b.id = 1'));
  AssertEquals('hql-syntax: query, column 27: expected «=», found the end of the query', QueryFault('update TBook b set b.Pages'));
  AssertEquals('hql-syntax', FaultCode(FBooks, 'update TBook b join b.Author a set b.Pages = 1'));
  AssertEquals('hql-syntax', FaultCode(FBooks, Update + 'b.Pages = 1 order by b.id'));
  AssertEquals('hql-syntax', FaultCode(FBooks, 'delete from TBook b where b.id = 1 limit 1'));
  AssertEquals('hql-syntax', FaultCode(FBooks, 'insert into TBook (Title) values (''x'')'));
  { each thing with its own method }
  AssertEquals('hql-change: TBookDao: the query is an «update» or a «delete»: it is run with Execute, and has no rows to read, to count or to cut',
    RunFault(FBooks.CreateQuery('delete TBook')));
  AssertEquals('hql-not-change: TBookDao: Execute is for an «update» or a «delete»: this query is read with List, First, Rows or FirstRow',
    ExecuteFault(FBooks.CreateQuery('from TBook')));
  AssertEquals('hql-param-missing', Copy(ExecuteFault(FBooks.CreateQuery(Update + 'b.Pages = :pages')), 0, 17));
  { with a name in the mapping }
  GBrokenQuery := 'update TBook b set b.Pages = b.Pages + :more';
  OrmMappingsChanged();
  NewUnitOfWork();
  AssertTrue(FBooks.Save(Book('x', 1, 1)) > 0);
  AssertEquals(1, FBooks.NamedQuery('broken').SetInteger('more', 4).Execute());
  AssertEquals('x:5:1|', BooksNow());
  GBrokenQuery := '';
  OrmMappingsChanged();
end;

procedure TPasbernateTests.JoinedListsOnSqlite;
begin
  Open(FFolder + '/joinedlists.sqlite');
  JoinedLists();
end;

{ A left join on a list, many to many, with a condition; "distinct" and the order. }
procedure TPasbernateTests.JoinedLists;
var
  Joined: TOrmSession;
begin
  SeedBooks();
  Run('insert into pb_favourites (author_id, book_id) values (1, 1)');
  Run('insert into pb_favourites (author_id, book_id) values (1, 3)');
  Run('insert into pb_favourites (author_id, book_id) values (1, 4)');
  Run('insert into pb_favourites (author_id, book_id) values (2, 1)');
  { an item that does not satisfy the condition is not a row more }
  AssertEquals('Calvino:La storia|Calvino:Il deserto|Morante:nil|Buzzati:nil|Calandra:nil|', Mixed(FAuthors.CreateQuery(
    'select a, f from TAuthor a left join a.Favourites f with f.Pages > 15 order by a.id, f.id')));
  AssertEquals(5, Int(FAuthors.CreateQuery('from TAuthor a left join a.Favourites f on f.Pages > 15').Count()));
  AssertEquals('Calvino:3|Morante:1|Buzzati:0|Calandra:0|', Table(FAuthors.CreateQuery(
    'select a.Name, count(f) from TAuthor a left join a.Favourites f group by a.id, a.Name order by a.id')));
  AssertEquals('Calvino:Calvino|Morante:null|Buzzati:null|Calandra:null|', Table(FAuthors.CreateQuery(
    'select a.Name, w.Name from TAuthor a left join a.Favourites f with f.Pages < 15 and a.id = 1 left join f.Author w order by a.id')));
  { the same for the fixed filter of the class of the list }
  GWhere := 'Pages > 15';
  OrmMappingsChanged();
  NewUnitOfWork();
  AssertEquals('Calvino:La storia|Calvino:Il deserto|Morante:nil|Buzzati:nil|Calandra:nil|', Mixed(FAuthors.CreateQuery(
    'select a, f from TAuthor a left join a.Favourites f order by a.id, f.id')));
  GWhere := '';
  OrmMappingsChanged();
  NewUnitOfWork();
  { distinct objects are as many as List gives, whatever orders them }
  AssertEquals('Calvino, Morante', Writers(FAuthors.CreateQuery('select distinct a from TAuthor a join a.Favourites f order by a.Name')));
  AssertEquals('Il deserto, Il barone, Il visconte, La storia', Shelf(FBooks.CreateQuery(
    'select distinct b from TBook b join b.Author w join w.Books o order by b.Author.Name, w.Name, b.Title')));
  AssertEquals('hql-distinct-order', FaultCode(FAuthors, 'select distinct a from TAuthor a join a.Favourites f order by f.Title'));
  AssertEquals('hql-distinct-order', FaultCode(FAuthors, 'select distinct a from TAuthor a join a.Books b order by lower(b.Title), a.Name'));
  AssertEquals('hql-distinct-order', FaultCode(FAuthors, 'select distinct a from TAuthor a join a.Favourites f order by f.Author.Name'));
  AssertEquals('hql-distinct-order', FaultCode(FAuthors, 'select distinct a from TAuthor a join TBook b on b.Author = a order by b.Title'));
  AssertEquals('hql-distinct-order', FaultCode(FBooks, 'select distinct b from TBook b right join b.Author a order by a.Name'));
  { the linked object is one for each }
  AssertEquals('Il barone, Il visconte, La storia, Il deserto, Anonimo', Shelf(FBooks.CreateQuery(
    'select distinct b from TBook b left join b.Author a order by a.id nulls last, b.id')));
  AssertEquals('hql-distinct-order: query, column 72: with «select distinct» the order is a property of the objects selected, or of one they are linked to: '
    + 'f.Title can have several for each of them (use «group by» and order by its min or max)',
    QueryFault('select distinct b from TBook b join b.Author a join a.Books f order by f.Title'));
  { the way that is suggested }
  AssertEquals('Calvino, Morante', Writers(FAuthors.CreateQuery(
    'select a from TAuthor a join a.Favourites f group by a order by max(f.Title) desc')));
  Joined := TOrmSession.Create(FDatabase);
  AssertEquals(2, Int(Joined.CreateQuery('select distinct a from TAuthor a join a.Favourites f').Count()));
end;

procedure TPasbernateTests.SubqueriesOnSqlite;
begin
  Open(FFolder + '/subqueries.sqlite');
  Subqueries();
end;

{ One line of the measure: the same query Rounds times, each in a unit of work of its own.
  Mode 0 objects, 1 rows of values, 2 SQL written by hand (Text is SQL), 3 the text read and
  translated but not run. }
procedure TPasbernateTests.Timed(const Title: string; OfBooks: Boolean; const Text: string; Pages: Int64; Rounds, Mode: Int);
var
  Started, Elapsed: Int64;
  Round, Seen: Int;
  Query: TOrmHql;
  Found: TList<TObject>;
  Rows: TList<TOrmRow>;
  Statement: TDbStatement;
  Read: string;
begin
  Seen := 0;
  Started := InstantNow().ToUnixMillis();
  for Round := 1 to Rounds do
  begin
    if Mode = 2 then
    begin
      Statement := FConnection.Prepare(Text);
      if Pages >= 0 then
        Statement.BindInteger('p', Pages);
      Seen := 0;
      while Statement.Next() do
      begin
        Read := Statement.AsText(0) + Statement.AsText(1);
        Seen := Seen + 1;
      end;
      Statement.Close();
      Continue;
    end;
    NewUnitOfWork();
    if OfBooks then
      Query := FBooks.CreateQuery(Text)
    else
      Query := FAuthors.CreateQuery(Text);
    if Mode = 3 then
      Continue;
    if Pages >= 0 then
      Query.SetInteger('p', Pages);
    if Mode = 1 then
    begin
      Rows := TList<TOrmRow>.Create();
      Query.Rows(Rows);
      Seen := Rows.Count;
    end
    else
    begin
      Found := TList<TObject>.Create();
      Query.List(Found);
      Seen := Found.Count;
    end;
  end;
  Elapsed := InstantNow().ToUnixMillis() - Started;
  WriteLn('bench|' + FOpened + '|' + Title + '|' + IntToStr(Seen) + '|' + IntToStr((Elapsed * 1000) div Rounds));
end;

{ What the forms of a subquery cost against a join, a list test and SQL written by hand: 300
  authors, 6 000 books, an index on the column of the link. Run with PASBERNATE_BENCH=1; each
  line is "bench|database|form|rows|microseconds per query". }
procedure TPasbernateTests.Measure;
var
  Index, Inner, Counter: Int;
  AuthorId: Int64;
  Named: TAuthor;
begin
  Run('delete from pb_favourites');
  Run('delete from pb_books');
  Run('delete from pb_authors');
  Run('create index pb_bench_books_author on pb_books (author_id)');
  Run('create index pb_bench_favourites_author on pb_favourites (author_id)');
  NewUnitOfWork();
  FConnection.BeginTransaction();
  Counter := 0;
  for Index := 1 to 300 do
  begin
    Named := Author('Author ' + IntToStr(Index), 1900 + (Index mod 90), 3.0 + (Index mod 20) / 10);
    AuthorId := FAuthors.Save(Named);
    if Index <= 250 then
      for Inner := 1 to 24 do
      begin
        Counter := Counter + 1;
        FBooks.Save(Book('Book ' + IntToStr(Counter), AuthorId, 10 + ((Counter * 7) mod 300)));
      end;
  end;
  FConnection.Commit();
  { the planner of each database knows the tables as they are now }
  if FOnMysql then
    Run('analyze table pb_authors, pb_books, pb_favourites')
  else
    Run('analyze');
  FConnection.StatementCache := 64;
  { the authors with a long book }
  Timed('long book: in (select)', False, 'from TAuthor a where a.id in (select b.Author.id from TBook b where b.Pages >= :p)', 290, 100, 0);
  Timed('long book: exists', False, 'from TAuthor a where exists (from TBook b where b.Author = a and b.Pages >= :p)', 290, 100, 0);
  Timed('long book: = any', False, 'from TAuthor a where a = any (select b.Author from TBook b where b.Pages >= :p)', 290, 100, 0);
  Timed('long book: join, distinct', False, 'select distinct a from TAuthor a join a.Books b where b.Pages >= :p', 290, 100, 0);
  Timed('long book: in (select), two values', False, 'select a.id, a.Name from TAuthor a where a.id in (select b.Author.id from TBook b where b.Pages >= :p)', 290, 100, 1);
  Timed('long book: SQL by hand', False, 'select a.id, a.name from pb_authors a where a.id in (select b.author_id from pb_books b where b.pages >= :p)', 290, 100, 2);
  { the authors without books }
  Timed('no books: not exists', False, 'from TAuthor a where not exists (from TBook b where b.Author = a)', -1, 100, 0);
  Timed('no books: is empty', False, 'from TAuthor a where a.Books is empty', -1, 100, 0);
  Timed('no books: size() = 0', False, 'from TAuthor a where size(a.Books) = 0', -1, 100, 0);
  Timed('no books: not in (select)', False, 'from TAuthor a where a.id not in (select b.Author.id from TBook b)', -1, 100, 0);
  Timed('no books: <> all', False, 'from TAuthor a where a <> all (select b.Author from TBook b)', -1, 100, 0);
  Timed('no books: SQL by hand', False, 'select a.id, a.name from pb_authors a where not exists (select 1 from pb_books b where b.author_id = a.id)', -1, 100, 2);
  { the longest book of each author }
  Timed('longest: = (select max)', True, 'from TBook b where b.Pages = (select max(x.Pages) from TBook x where x.Author = b.Author)', -1, 5, 0);
  Timed('longest: >= all', True, 'from TBook b where b.Pages >= all (select x.Pages from TBook x where x.Author = b.Author)', -1, 5, 0);
  Timed('longest: SQL by hand', False, 'select b.id, b.title from pb_books b where b.pages = (select max(x.pages) from pb_books x where x.author_id = b.author_id)', -1, 5, 2);
  { how many books each author has }
  Timed('count: subquery in select', False, 'select a.Name, (select count(*) from TBook b where b.Author = a) from TAuthor a', -1, 100, 1);
  Timed('count: left join, group by', False, 'select a.Name, count(b) from TAuthor a left join a.Books b group by a.Name', -1, 100, 1);
  Timed('count: SQL by hand', False, 'select a.name, (select count(*) from pb_books b where b.author_id = a.id) from pb_authors a', -1, 100, 2);
  { what a query costs before its rows: none are found; and the text read again without running it }
  Timed('no rows: no subquery', False, 'from TAuthor a where a.id = -1', -1, 1000, 0);
  Timed('no rows: exists', False, 'from TAuthor a where a.id = -1 and exists (from TBook b where b.Author = a and b.Pages >= :p)', 290, 1000, 0);
  Timed('no rows: three subqueries', False, 'from TAuthor a where a.id = -1 and exists (from TBook b where b.Author = a and b.Pages >= :p) '
    + 'and a.id in (select b.Author.id from TBook b where b.Pages < (select max(x.Pages) from TBook x))', 290, 1000, 0);
  Timed('no rows: SQL by hand', False, 'select a.id, a.name from pb_authors a where a.id = -1', -1, 1000, 2);
  Timed('text only: three subqueries', False, 'from TAuthor a where exists (from TBook b where b.Author = a and b.Pages >= :p) '
    + 'and a.id in (select b.Author.id from TBook b where b.Pages < (select max(x.Pages) from TBook x))', -1, 2000, 3);
end;

{ The query language: a query between parentheses inside another: in, exists, and as one value. }
procedure TPasbernateTests.Subqueries;
begin
  SeedAuthors();
  AssertTrue(FBooks.Save(Book('Il barone', 1, 10)) > 0);
  AssertTrue(FBooks.Save(Book('Il visconte', 1, 20)) > 0);
  AssertTrue(FBooks.Save(Book('La storia', 2, 30)) > 0);
  AssertTrue(FBooks.Save(Book('Anonimo', 0, 5)) > 0);
  Run('insert into pb_favourites (author_id, book_id) values (2, 1)');
  Run('insert into pb_favourites (author_id, book_id) values (2, 3)');
  Run('insert into pb_favourites (author_id, book_id) values (3, 1)');
  NewUnitOfWork();
  { in and not in: the rows of another query }
  AssertEquals('Calvino, Morante', Writers(FAuthors.CreateQuery(
    'from TAuthor a where a.id in (select b.Author.id from TBook b where b.Pages >= 20)')));
  AssertEquals('Buzzati, Calandra', Writers(FAuthors.CreateQuery(
    'from TAuthor a where a.id not in (select b.Author.id from TBook b where b.Pages > 6)')));
  AssertEquals('Morante', Writers(FAuthors.CreateQuery(
    'from TAuthor a where a.id in (select distinct b.Author.id from TBook b where b.Pages >= :least)').SetInteger('least', 25)));
  AssertEquals(2, Int(FAuthors.CreateQuery('from TAuthor a where a.id in (select b.Author.id from TBook b where b.Pages >= 20)').Count()));
  { exists: the subquery names the alias of the query around it }
  AssertEquals('Calvino, Morante', Writers(FAuthors.CreateQuery(
    'from TAuthor a where exists (select b.id from TBook b where b.Author.id = a.id and b.Pages > 15)')));
  AssertEquals('Calvino, Morante', Writers(FAuthors.CreateQuery('from TAuthor a where exists (from TBook b where b.Author.id = a.id)')));
  AssertEquals('Buzzati, Calandra', Writers(FAuthors.CreateQuery(
    'from TAuthor a where not exists (from TBook b where b.Author.id = a.id) order by a.Name')));
  AssertEquals('Calvino', Writers(FAuthors.CreateQuery(
    'from TAuthor a where a.Name like ''Cal%'' and exists (from TBook b where b.Author.id = a.id)')));
  { one value: compared like a column }
  AssertEquals('La storia', Shelf(FBooks.CreateQuery('from TBook b where b.Pages = (select max(x.Pages) from TBook x)')));
  AssertEquals('Il visconte, La storia', Shelf(FBooks.CreateQuery(
    'from TBook b where b.Pages > 6 and b.Pages = (select max(x.Pages) from TBook x where x.Author.id = b.Author.id)')));
  AssertEquals('Calvino', Writers(FAuthors.CreateQuery(
    'from TAuthor a where (select count(*) from TBook b where b.Author.id = a.id) >= 2')));
  AssertEquals('Il barone', Shelf(FBooks.CreateQuery(
    'from TBook b where b.Pages < (select avg(x.Pages) from TBook x where x.Pages > 6) and b.Pages > 6')));
  { joins and paths inside the subquery, and a path of the query around it }
  AssertEquals('Il barone, La storia', Shelf(FBooks.CreateQuery(
    'from TBook b where b.id in (select f.id from TAuthor a join a.Favourites f where a.Name = ''Morante'')')));
  AssertEquals('Morante', Writers(FAuthors.CreateQuery(
    'from TAuthor a where a.id in (select b.Author.id from TBook b where b.Author.Rating > 4.6)')));
  AssertEquals('La storia', Shelf(FBooks.CreateQuery(
    'from TBook b where exists (select a.id from TAuthor a where a.Name = b.Author.Name and a.Rating > 4.6)')));
  { one inside another; the same alias inside hides the one outside }
  AssertEquals('Morante', Writers(FAuthors.CreateQuery(
    'from TAuthor a where a.id in (select b.Author.id from TBook b where b.Pages = (select max(x.Pages) from TBook x))')));
  AssertEquals('La storia', Shelf(FBooks.CreateQuery('from TBook b where b.Pages = (select max(b.Pages) from TBook b)')));
  { all, every, any, some: the comparison with every row of the subquery, or with some }
  AssertEquals('La storia', Shelf(FBooks.CreateQuery('from TBook b where b.Pages >= all (select x.Pages from TBook x)')));
  AssertEquals('Il visconte', Shelf(FBooks.CreateQuery(
    'from TBook b where b.Pages > any (select x.Pages from TBook x where x.Author.id = b.Author.id)')));
  AssertEquals('Morante', Writers(FAuthors.CreateQuery(
    'from TAuthor a where :pages = some (select b.Pages from TBook b where b.Author.id = a.id)').SetInteger('pages', 30)));
  AssertEquals('Buzzati, Calandra, Morante', Writers(FAuthors.CreateQuery(
    'from TAuthor a where 15 < every (select b.Pages from TBook b where b.Author.id = a.id) order by a.Name')));
  AssertEquals('Buzzati, Calandra', Writers(FAuthors.CreateQuery(
    'from TAuthor a where a.id <> all (select b.Author.id from TBook b where b.Pages > 6) order by a.Name')));
  AssertEquals('Calvino', Writers(FAuthors.CreateQuery(
    'from TAuthor a where a.Rating < 4.6 and not (a.id <> all (select b.Author.id from TBook b where b.Pages > 6))')));
  { under a «not», with a NULL among the rows of the subquery (an author without a date of birth): the
    comparison with that row is unknown, so «all» is unknown where no row says no, and «any» is
    unknown where no row says yes; the row is dropped, on every database the same }
  AssertEquals(Int(Number('select count(*) from pb_authors where born < (select max(born) from pb_authors)')),
    Int(FAuthors.CreateQuery('from TAuthor a where not (a.Born >= all (select x.Born from TAuthor x))').Count()));
  AssertEquals(0, Int(FAuthors.CreateQuery('from TAuthor a where not (a.Born > any (select x.Born from TAuthor x))').Count()));
  AssertTrue(Number('select count(*) from pb_authors where born is null') >= 1);
  AssertTrue(Number('select count(*) from pb_authors where born < (select max(born) from pb_authors)') >= 1);
  AssertEquals('Calvino, Morante', Writers(FAuthors.CreateQuery(
    'from TAuthor a where 25 <= any (select sum(b.Pages) from TBook b where b.Author.id = a.id group by b.Author.id) order by a.Name')));
  { objects compared as objects: by their keys }
  AssertEquals('Calvino, Morante', Writers(FAuthors.CreateQuery(
    'from TAuthor a where exists (from TBook b where b.Author = a) order by a.Name')));
  AssertEquals('Calvino, Morante', Writers(FAuthors.CreateQuery(
    'from TAuthor a where a in (select b.Author from TBook b where b.Pages >= 20) order by a.Name')));
  AssertEquals('Buzzati, Calandra', Writers(FAuthors.CreateQuery(
    'from TAuthor a where a <> all (select b.Author from TBook b where b.Pages > 6) order by a.Name')));
  AssertEquals('La storia', Shelf(FBooks.CreateQuery('from TBook b where b.Author = :who').SetInteger('who', 2)));
  { the book of nobody has 0 in the column, not NULL }
  AssertEquals(0, Int(FBooks.CreateQuery('from TBook b where b.Author is null').Count()));
  AssertEquals(4, Int(FBooks.CreateQuery('from TBook b where b.Author is not null').Count()));
  AssertEquals(4, Int(FAuthors.CreateQuery('from TAuthor a where a.id in (select b from TBook b)').Count()));
  { member of, in elements(): one of the items of a list; exists elements(): the list has items }
  AssertEquals('Morante', Writers(FAuthors.CreateQuery('from TAuthor a where :book member of a.Favourites').SetInteger('book', 3)));
  AssertEquals('Calandra, Calvino', Writers(FAuthors.CreateQuery(
    'from TAuthor a where :book not member of a.Favourites order by a.Name').SetInteger('book', 1)));
  AssertEquals('Il barone, La storia', Shelf(FBooks.CreateQuery(
    'from TBook b where exists (from TAuthor a where b member of a.Favourites) order by b.Title')));
  AssertEquals('Il barone, Il visconte', Shelf(FBooks.CreateQuery(
    'from TBook b where exists (from TAuthor a where b in elements(a.Books) and a.Name = ''Calvino'') order by b.Title')));
  AssertEquals('Anonimo, La storia', Shelf(FBooks.CreateQuery(
    'from TBook b where not exists (from TAuthor a where b in elements(a.Books) and a.Name = ''Calvino'') order by b.Title')));
  AssertEquals('Calvino, Morante', Writers(FAuthors.CreateQuery('from TAuthor a where exists elements(a.Books) order by a.Name')));
  { a subquery among the values of select }
  AssertEquals('Buzzati:0|Calandra:0|Calvino:2|Morante:1|', Table(FAuthors.CreateQuery(
    'select a.Name, (select count(*) from TBook b where b.Author.id = a.id) from TAuthor a order by a.Name')));
  AssertEquals('Calvino:20|Morante:30|', Table(FAuthors.CreateQuery(
    'select a.Name, (select max(b.Pages) from TBook b where b.Author.id = a.id) from TAuthor a '
    + 'where exists (from TBook b where b.Author.id = a.id) order by a.Name')));
  { what does not stand }
  AssertEquals('hql-syntax', FaultCode(FAuthors, 'from TAuthor a where a.id = all (1, 2)'));
  AssertEquals('hql-sub-one', FaultCode(FAuthors, 'from TAuthor a where a.id = any (select b.id, b.Pages from TBook b)'));
  AssertEquals('hql-type', FaultCode(FAuthors, 'from TAuthor a where a.Name = any (select b.Pages from TBook b)'));
  AssertEquals('hql-sub-one', FaultCode(FAuthors, 'from TAuthor a where a.id in (select b.id, b.Pages from TBook b)'));
  AssertEquals('hql-sub-one', FaultCode(FAuthors, 'from TAuthor a where a.id = (from TBook b)'));
  AssertEquals('hql-unknown-class', FaultCode(FAuthors, 'from TAuthor a where exists (from TNobody n)'));
  AssertEquals('hql-type', FaultCode(FAuthors, 'from TAuthor a where a.Name in (select b.Pages from TBook b)'));
  AssertEquals('hql-no-property', FaultCode(FAuthors, 'from TAuthor a where exists (from TBook b where b.Writer = 1)'));
  AssertEquals('hql-entity-path', FaultCode(FAuthors, 'from TAuthor a where upper(a) = ''X'''));
  AssertEquals('hql-entity-path', FaultCode(FBooks, 'from TBook b where b.Author > 1'));
  AssertEquals('hql-type', FaultCode(FAuthors, 'from TAuthor a where a in (select b from TBook b)'));
  AssertEquals('hql-type', FaultCode(FAuthors, 'from TAuthor a where a member of a.Books'));
  AssertEquals('hql-not-list', FaultCode(FBooks, 'from TBook b where b member of b.Author'));
  AssertEquals(4, Int(FAuthors.CreateQuery('from TAuthor a where a.id in (select b.id from TBook b order by b.id)').Count()));
  AssertEquals('hql-syntax', FaultCode(FAuthors, 'from TAuthor a where exists (from TBook b join fetch b.Author)'));
  AssertEquals('hql-syntax', FaultCode(FAuthors, 'from TAuthor a where exists (a.id)'));
  AssertEquals('hql-aggregate-where', FaultCode(FAuthors, 'from TAuthor a where exists (from TBook b where max(b.Pages) > 1)'));
  if GetEnvironmentVariable('PASBERNATE_BENCH') <> '' then
    Measure();
end;

{ What a query written as text gives, or the code of what is wrong with it. All that is not as expected is kept,
  for one message. The parameters have always the same values. }
procedure TPasbernateTests.Tries(const Expected, Text: string);
var
  Query: TOrmHql;
  Got: string;
  Found: TList<TObject>;
begin
  try
    Query := TOrmSession.Create(FDatabase).CreateQuery(Text);
    if Pos(':least', Text) >= 0 then
      Query.SetInteger('least', 15);
    if Pos(':cut', Text) >= 0 then
      Query.SetInteger('cut', 1);
    if Pos(':title', Text) >= 0 then
      Query.SetText('title', 'Il barone');
    if Pos(':nothing', Text) >= 0 then
      Query.SetNull('nothing');
    if Pos('|', Expected) >= 0 then
      Got := Mixed(Query)
    else
    begin
      Found := TList<TObject>.Create();
      Query.List(Found);
      Got := Names(Found);
    end;
  except
    on E: EOrmMapping do
      Got := E.Fault;
    on E: Exception do
      Got := E.ClassName + ' ' + E.Message;
  end;
  if Got <> Expected then
    FWrong := FWrong + #10 + Text + #10 + '  expected ' + Expected + #10 + '  got      ' + Got;
end;

procedure TPasbernateTests.QuerySetsOnSqlite;
begin
  Open(FFolder + '/querysets.sqlite');
  QuerySets();
end;

{ The query language: queries put together, of values. }
procedure TPasbernateTests.QuerySets;
begin
  SeedBooks();
  Run('insert into pb_favourites (author_id, book_id) values (1, 3)');
  Run('insert into pb_favourites (author_id, book_id) values (1, 4)');
  Run('insert into pb_favourites (author_id, book_id) values (2, 1)');
  Run('insert into pb_favourites (author_id, book_id) values (2, 3)');
  FWrong := '';
  Tries('Buzzati|Calandra|Calvino|Il deserto|La storia|Morante|', 'select a.Name from TAuthor a union select b.Title from TBook b where b.Pages > 25 order by 1');
  Tries('1|1|1|2|', 'select b.AuthorId from TBook b where b.AuthorId = 1 union all select a.id from TAuthor a where a.id < 3 order by 1');
  Tries('1|2|', 'select b.AuthorId from TBook b where b.AuthorId = 1 union select a.id from TAuthor a where a.id < 3 order by 1');
  Tries('3|2|1|', 'select b.AuthorId from TBook b intersect select a.id from TAuthor a order by 1 desc');
  Tries('4|', 'select a.id from TAuthor a except select b.AuthorId from TBook b');
  { the order is by what the first selects: its name, its position, its property; limits are of the whole }
  Tries('La storia:30|Il visconte:20|Il barone:10|', 'select b.Title as t, b.Pages from TBook b union select a.Name, a.id from TAuthor a order by Pages desc, t limit 3 offset'
    + ' 1');
  Tries('Il barone|Il deserto|', 'select b.Title from TBook b union select b.Title from TBook b order by b.Title offset 1 rows fetch next 2 rows only');
  { between parentheses, each with its own order and limit, or several put together first }
  Tries('Anonimo|Il deserto|', '(select b.Title from TBook b order by b.Pages desc limit 1) union all (select b.Title from TBook b order by b.Pages limi'
    + 't :cut) order by 1');
  Tries('3|4|', 'select a.id from TAuthor a except (select b.AuthorId from TBook b intersect select a.id from TAuthor a where a.id < 3) o'
    + 'rder by 1');
  Tries('2|', 'select a.id from TAuthor a where a.id = 1 union select a.id from TAuthor a where a.id = 2 except select b.AuthorId from '
    + 'TBook b where b.id = 1');
  Tries('Il barone|', '(select b.Title from TBook b order by b.id) limit 1');
  { values and parameters have the type of their column; whole numbers with decimals; NULL }
  Tries('4.5|10|', 'select b.Pages from TBook b where b.id = 1 union select a.Rating from TAuthor a where a.id = 1 order by 1');
  Tries('author:1|book:1|a much longer text:2|', 'select ''book'' as what, b.id as n from TBook b where b.id = 1 union select ''author'', a.id from TAuthor a where a.id = 1 u'
    + 'nion select ''a much longer text'', 2 from TBook b where b.id = 1 order by n, what');
  Tries('null:1|7:1|null:2|', 'select :nothing, b.id from TBook b where b.id = 1 union select :nothing, b.id from TBook b where b.id = 2 union all sele'
    + 'ct 7, a.id from TAuthor a where a.id = 1 order by 2, 1 nulls first');
  Tries('1:2.5|1:10|2:1|', 'select b.id, b.Pages from TBook b where b.id = 1 union all select 1, 2.5 from TBook b where b.id = 1 union all select 2,'
    + ' 1 from TBook b where b.id = 1 order by 1, 2');
  Tries('1906-03-09|1923-03-09|null|', 'select a.Born from TAuthor a where a.id > 2 union select a.Born from TAuthor a where a.id = 1 order by 1 nulls last');
  Tries('null|1923-03-09|1906-03-09|', 'select a.Born from TAuthor a where a.id > 2 union select a.Born from TAuthor a where a.id = 1 order by a.Born desc nulls'
    + ' first');
  { grouped, and with the same value twice }
  Tries('all:5|Calvino:2|Buzzati:1|Morante:1|', 'select a.Name, count(b) as n from TAuthor a join a.Books b group by a.Name union all select ''all'', count(*) from TBook b'
    + ' order by n desc, 1');
  Tries('0:2|1:1|2:2|2:5|', 'select b.Pages / :least, count(*) from TBook b group by b.Pages / :least union all select 2, count(*) from TBook b havin'
    + 'g count(*) > 1 order by 1, 2');
  { inside another query }
  Tries('Calvino, Calandra', 'from TAuthor a where a.id in (select b.AuthorId from TBook b where b.Pages < 15 union select 4 from TBook b where b.id ='
    + ' 1) order by a.id');
  Tries('Morante, Buzzati', 'from TAuthor a where a.id not in ((select b.AuthorId from TBook b where b.Pages < 15) union (select 4 from TBook b where'
    + ' b.id = 1)) order by a.id');
  Tries('Morante, Buzzati', 'from TAuthor a where exists (from TBook b where b.Author = a and b.Pages > 5 intersect from TBook c where c.Pages > 25) '
    + 'order by a.id');
  Tries('Buzzati, Calandra', 'from TAuthor a where a.id in (select b.AuthorId from TBook b where b.AuthorId > 0 union select w.id from TAuthor w order'
    + ' by 1 desc limit 2) order by a.id');
  Tries('Calvino, Buzzati', 'from TAuthor a where a.id in ((select b.AuthorId from TBook b order by b.Pages desc limit 1) union (select 1 from TBook '
    + 'b where b.id = 1)) order by a.id');
  Tries('Calvino:20|Morante:30|Buzzati:40|Calandra:0|', 'select a.Name, (select coalesce(max(b.Pages), 0) from TBook b where b.Author = a union select 0 from TBook b where b.id '
    + '= 1 order by 1 desc limit 1) from TAuthor a order by a.id');
  Tries('Il deserto', 'from TBook b where b.Pages >= all (select x.Pages from TBook x union select 35 from TBook x where x.id = 1)');
  Tries('Il visconte, La storia, Il deserto', 'from TBook b where b.Pages > any (select x.Pages from TBook x where x.id = 1 union all select 100 from TBook x where x.i'
    + 'd = 1) order by b.id');
  { the words are names where no query follows }
  Tries('La storia', 'from TBook union where union.Pages = 30');
  Tries('Il barone|', 'select b.Title except from TBook b where b.id = 1');
  Tries('1|4|', 'from TAuthor a where a.id = 1 select a.id union from TAuthor a where a.id = 4 select a.id order by id');
  { what does not stand }
  Tries('hql-set-all', 'select b.id from TBook b except all select a.id from TAuthor a');
  Tries('hql-set-mixed', 'select b.id from TBook b union select a.id from TAuthor a intersect select a.id from TAuthor a');
  Tries('hql-set-size', 'select b.id from TBook b union select a.id, a.Name from TAuthor a');
  Tries('hql-type', 'select b.id from TBook b union select a.Name from TAuthor a');
  Tries('hql-type', 'select b.id from TBook b union from TBook b');
  Tries('hql-set-order', 'select b.id, b.Title from TBook b union select a.id, a.Name from TAuthor a order by b.Pages');
  Tries('hql-set-order', 'select b.id, b.Title from TBook b union select a.id, a.Name from TAuthor a order by lower(b.Title)');
  Tries('hql-order-position', 'select b.id from TBook b union select a.id from TAuthor a order by 2');
  Tries('hql-sub-one', 'from TBook b where b.id in (select b.id from TBook b union select a.id, a.Name from TAuthor a)');
  Tries('hql-syntax', 'select b.id from TBook b order by b.id union select a.id from TAuthor a');
  Tries('hql-syntax', '(select b.id from TBook b union select a.id from TAuthor a');
  AssertEquals('', FWrong);
end;

procedure TPasbernateTests.QuerySetObjectsOnSqlite;
begin
  Open(FFolder + '/querysetobjects.sqlite');
  QuerySetObjects();
end;

{ The query language: queries put together, of objects. }
procedure TPasbernateTests.QuerySetObjects;
var
  Barone: TBook;
  Message: string;
begin
  SeedBooks();
  Run('insert into pb_favourites (author_id, book_id) values (1, 3)');
  Run('insert into pb_favourites (author_id, book_id) values (1, 4)');
  Run('insert into pb_favourites (author_id, book_id) values (2, 1)');
  Run('insert into pb_favourites (author_id, book_id) values (2, 3)');
  FWrong := '';
  Tries('Il barone, Il visconte, Anonimo', 'from TBook b where b.Pages < 15 union from TBook b where b.Author.Name = ''Calvino''');
  Tries('Il barone, Il barone, Il visconte, Anonimo', 'from TBook b where b.Pages < 15 union all from TBook b where b.Author.Name = ''Calvino''');
  Tries('Il barone', 'select b from TBook b where b.Pages < 15 intersect from TBook x where x.Author.Name = ''Calvino''');
  Tries('Anonimo', 'from TBook b where b.Pages < 15 except from TBook x where x.Author.Name = ''Calvino''');
  Tries('Il visconte, Il barone', 'from TBook b where b.Pages < 15 union from TBook b where b.Author.Name = ''Calvino'' order by b.Title desc limit 2');
  Tries('Anonimo, Il barone, Il visconte', 'from TBook where Pages < 15 union from TBook where AuthorId = 1 order by Pages');
  Tries('Buzzati, Morante', 'select a from TBook b join b.Author a except select w from TAuthor w where w.id = 1 order by a.Born nulls last');
  Tries('Calvino, Calandra', '(from TAuthor a order by a.id limit 1) union (from TAuthor a order by a.id desc limit :cut)');
  Tries('Anonimo:nobody|Il deserto:Buzzati|La storia:Morante|', 'select b, a.Name from TBook b join b.Author a where b.Pages > 25 union all select b, ''nobody'' from TBook b where b.Autho'
    + 'rId = 0 order by b.Title');
  Tries('Il visconte:Calvino|La storia:Morante|nil:Calandra|', 'select b, a from TAuthor a left join a.Books b where a.id = 4 union select b, b.Author from TBook b where b.Pages in (20'
    + ', 30) order by 2');
  Tries('hql-type', 'from TBook b union from TLongBook b');
  Tries('hql-type', 'from TBook b union select b.id from TBook b');
  Tries('hql-set-fetch', 'from TBook b join fetch b.Author union from TBook b');
  Tries('hql-set-order', 'from TBook b union from TBook b order by b.Author.Name');
  AssertEquals('', FWrong);
  AssertEquals(3, Int(FBooks.CreateQuery('from TBook b where b.Pages < 15 union from TBook b where b.AuthorId = 1').Count()));
  AssertEquals(4, Int(FBooks.CreateQuery('from TBook b where b.Pages < 15 union all from TBook b where b.AuthorId = 1').Count()));
  AssertEquals('Il visconte', Shelf(FBooks.CreateQuery('from TBook b where b.Pages < 15 union from TBook b where b.AuthorId = 1 limit 5').SetFirst(1).SetMax(1)));
  { the objects of the session }
  Barone := TBook(FBooks.Find(1));
  AssertTrue(FBooks.CreateQuery('from TBook b where b.id = 1 union from TBook b where b.id = 2').First() = Barone);
  Barone.Pages := 11;
  AssertEquals(1, FBooks.Flush());
  AssertEquals(11, Int(Number('select pages from pb_books where id = 1')));
  Message := '';
  try
    FBooks.CreateQuery('select b.id from TBook b union select a.id from TAuthor a').Count();
  except
    on E: EOrmMapping do
      Message := E.Fault;
  end;
  AssertEquals('hql-count-grouped', Message);
  { a Boolean kept as two texts, with one that is a value and one that is a number }
  GTrueText := 'S';
  GFalseText := 'N';
  OrmMappingsChanged();
  NewUnitOfWork();
  Run('update pb_authors set note = ''S''');
  Run('update pb_authors set note = ''N'' where id = 3');
  FWrong := '';
  Tries('1:1|2:1|3:0|4:1|9:0|', 'select a.id as n, a.Active from TAuthor a union all select 9, false from TBook b where b.id = 1 order by n');
  Tries('Calvino, Morante, Calandra', 'from TAuthor a where a.Active is not distinct from true order by a.id');
  GTrueText := '';
  GFalseText := '';
  OrmMappingsChanged();
  AssertEquals('', FWrong);
end;

procedure TPasbernateTests.QueryInsideOnSqlite;
begin
  Open(FFolder + '/queryinside.sqlite');
  QueryInside();
end;

{ The query language: subqueries with an order and a limit, lists as sources. }
procedure TPasbernateTests.QueryInside;
begin
  SeedBooks();
  Run('insert into pb_favourites (author_id, book_id) values (1, 3)');
  Run('insert into pb_favourites (author_id, book_id) values (1, 4)');
  Run('insert into pb_favourites (author_id, book_id) values (2, 1)');
  Run('insert into pb_favourites (author_id, book_id) values (2, 3)');
  FWrong := '';
  Tries('Morante, Buzzati', 'from TAuthor a where a.id in (select b.AuthorId from TBook b order by b.Pages desc limit 2) order by a.id');
  Tries('Buzzati', 'from TAuthor a where a.id in (select b.AuthorId from TBook b order by b.Pages desc fetch first :cut rows only)');
  Tries('Calvino, Morante', 'from TAuthor a where a.id in (select b.AuthorId from TBook b order by b.Pages desc offset 1) order by a.id');
  Tries('Calvino, Morante, Calandra', 'from TAuthor a where a.id not in (select b.AuthorId from TBook b order by b.Pages desc limit 1) order by a.id');
  Tries('Il visconte, La storia, Il deserto, Anonimo', 'from TBook b where b.Pages = (select x.Pages from TBook x where x.Author = b.Author order by x.Pages desc limit 1) order'
    + ' by b.id');
  Tries('La storia, Il deserto', 'from TBook b where b.Pages > all (select x.Pages from TBook x order by x.Pages limit 3) order by b.id');
  Tries('Calvino', 'from TAuthor a where a.id in (select b.AuthorId from TBook b where b.AuthorId > 0 group by b.AuthorId order by count(*) '
    + 'desc limit 1)');
  Tries('Calvino', 'from TAuthor a where a.id in (select b.AuthorId from TBook b where b.AuthorId > 0 group by 1 having count(*) > 1 order b'
    + 'y count(*) desc nulls last, 1 limit 1)');
  Tries('Calandra', 'from TAuthor a where a.id = (select w.id from TAuthor w order by w.Born nulls first, w.id limit 1)');
  Tries('Calvino, Morante, Buzzati', 'from TAuthor a where exists (from TBook b where b.Author = a order by b.Title limit 1) order by a.id');
  Tries('Calvino', 'from TAuthor a where exists (from TBook b where b.Author = a offset 1)');
  { the items of a list: the highest, the lowest, all, any }
  Tries('1:2:3|2:3:1|3:4:null|4:null:null|', 'select a.id, max(elements(a.Books)), min(elements(a.Favourites)) from TAuthor a order by a.id');
  Tries('Il visconte, La storia, Il deserto', 'from TBook b where b = max(elements(b.Author.Books)) order by b.id');
  Tries('Buzzati, Calandra', 'from TAuthor a where 3 > all(elements(a.Favourites)) order by a.id');
  Tries('Calvino, Morante', 'from TAuthor a where not (3 > all(elements(a.Favourites))) order by a.id');
  Tries('Calvino, Morante', 'from TAuthor a where 3 = any(elements(a.Favourites)) order by a.id');
  Tries('Calvino', 'from TAuthor a where 4 <= some(elements(a.Favourites))');
  Tries('La storia', 'from TBook b where exists (from TAuthor a where b = any(elements(a.Favourites)) and a.id = 1) and b.Pages < 35');
  { a list, or a linked object, of the query around }
  Tries('Calvino:30|Morante:30|Buzzati:40|Calandra:null|', 'select a.Name, (select sum(b.Pages) from a.Books b) from TAuthor a order by a.id');
  Tries('1:1|2:0|3:0|4:0|', 'select a.id, (select count(*) from a.Favourites f where f.Pages > 35) from TAuthor a order by a.id');
  Tries('Morante|Morante|null|null|', 'select (select max(w.Name) from a.Favourites f join f.Author w) from TAuthor a order by a.id');
  Tries('Il barone', 'from TBook b where exists (from b.Author.Books x where x.Pages > b.Pages)');
  Tries('Il barone, Il visconte, La storia', 'from TBook b where exists (from b.Author w where w.Rating > 4.4) order by b.id');
  Tries('2|2|2|0|0|', 'select (select count(*) from b.Author.Favourites f) from TBook b order by b.id');
  Tries('Il deserto', 'from TBook where exists (from Author.Books x where x.Pages = 40)');
  Tries('Il barone, Il visconte', 'from TBook b where exists (from b.Author.Favourites f where f.Author.Name = ''Buzzati'') order by b.id');
  Tries('Calvino, Calandra', 'from TAuthor a where 25 > all (select Pages from a.Books) order by a.id');
  Tries('5|5|5|5|', 'select (select count(*) from a.Books b right join TBook x on x.id = b.id) from TAuthor a order by a.id');
  Tries('2|1|1|0|', 'select (select count(b) from a.Books b right join TBook x on x.id = b.id) from TAuthor a order by a.id');
  Tries('Calvino:2|Morante:1|Buzzati:1|', 'select a.Name, count(b) from TAuthor a join a.Books b group by a.id, a.Name having exists (from a.Books x) order by a.id');
  Tries('hql-join-value', 'from TAuthor a where exists (from a.Name x)');
  Tries('hql-no-property', 'from TAuthor a where exists (from a.Novels x)');
  Tries('hql-through-list', 'from TAuthor a where exists (from a.Books.Author x)');
  Tries('hql-elements', 'select sum(elements(a.Books)) from TAuthor a');
  Tries('hql-elements', 'from TAuthor a where elements(a.Books) = 1');
  Tries('hql-not-list', 'select max(elements(b.Author)) from TBook b');
  Tries('hql-syntax', 'from a.Books b');
  Tries('hql-order-position', 'from TAuthor a where a.id in (select b.id from TBook b order by 2)');
  AssertEquals('', FWrong);
  { what MariaDB has no way to say: refused there and on MySQL, which looks the same from here }
  if FOnMysql then
    AssertEquals('hql-sub-limit', FaultCode(FBooks, 'from TBook b where b.id in (select x.id from TBook x where x.Author = b.Author order by x.Pages desc limit 1)'))
  else
    AssertEquals('Il visconte, La storia, Il deserto, Anonimo', Shelf(FBooks.CreateQuery(
      'from TBook b where b.id in (select x.id from TBook x where x.Author = b.Author order by x.Pages desc limit 1) order by b.id')));
  { the fixed filter of the class of the list }
  GWhere := 'Pages > 15';
  OrmMappingsChanged();
  NewUnitOfWork();
  AssertEquals('1:2|1:1|1:0|0:0|', Table(FAuthors.CreateQuery(
    'select (select count(*) from a.Books b), (select count(*) from a.Favourites f) from TAuthor a order by a.id')));
  GWhere := '';
  OrmMappingsChanged();
  NewUnitOfWork();
  { where rows change }
  Changed('update TBook b set b.Pages = (select max(x.Pages) from b.Author.Books x) where b.AuthorId > 0');
  AssertEquals('Il barone:20:1|Il visconte:20:1|La storia:30:2|Il deserto:40:3|Anonimo:5:0|', BooksNow());
  AssertEquals(1, FAuthors.CreateQuery('delete from TAuthor a where not exists (from a.Books b)').Execute());
  AssertEquals(1, Changed('delete from TBook b where b.Author.id = 3 and b = max(elements(b.Author.Books))'));
  AssertEquals(1, Changed('delete from TBook b where b.id in (select x.id from TBook x order by x.Pages limit 1)'));
  AssertEquals('Il barone:20:1|Il visconte:20:1|La storia:30:2|', BooksNow());
end;

procedure TPasbernateTests.QueryTuplesOnSqlite;
begin
  Open(FFolder + '/querytuples.sqlite');
  QueryTuples();
end;

{ The query language: several values together; is distinct from; positions in "group by". }
procedure TPasbernateTests.QueryTuples;
begin
  SeedBooks();
  Run('insert into pb_favourites (author_id, book_id) values (1, 3)');
  Run('insert into pb_favourites (author_id, book_id) values (1, 4)');
  Run('insert into pb_favourites (author_id, book_id) values (2, 1)');
  Run('insert into pb_favourites (author_id, book_id) values (2, 3)');
  FWrong := '';
  Tries('Il visconte', 'from TBook b where (b.AuthorId, b.Pages) = (1, 20)');
  Tries('Il barone, La storia, Il deserto, Anonimo', 'from TBook b where (b.AuthorId, b.Pages) <> (1, 20) order by b.id');
  Tries('Il visconte, La storia, Il deserto', 'from TBook b where (b.AuthorId, b.Pages) > (1, 10) order by b.id');
  Tries('Il barone, Il visconte, Anonimo', 'from TBook b where (b.AuthorId, b.Pages) <= (1, 20) order by b.id');
  Tries('Il barone, Il deserto', 'from TBook b where (b.AuthorId, b.Pages) in ((1, 10), (3, 40), (2, :cut)) order by b.id');
  Tries('Il visconte, La storia, Anonimo', 'from TBook b where (b.AuthorId, b.Pages) not in ((1, 10), (3, 40)) order by b.id');
  Tries('Il visconte, La storia, Il deserto, Anonimo', 'from TBook b where (b.AuthorId, b.Pages) in (select x.AuthorId, max(x.Pages) from TBook x group by x.AuthorId) order by '
    + 'b.id');
  Tries('Il barone', 'from TBook b where (b.AuthorId, b.Pages) not in (select x.AuthorId, max(x.Pages) from TBook x group by x.AuthorId)');
  Tries('Il visconte', 'from TBook b where (b.AuthorId, b.Pages) = (select x.AuthorId, x.Pages from TBook x where x.id = 2)');
  Tries('Il deserto', 'from TBook b where (select x.AuthorId, x.Pages from TBook x where x.id = 3) < (b.AuthorId, b.Pages)');
  Tries('La storia, Il deserto', 'from TBook b where (b.AuthorId, b.Pages) in (select x.AuthorId, x.Pages from TBook x order by x.Pages desc limit 2) orde'
    + 'r by b.id');
  Tries('Il barone, Il deserto', 'from TBook b where (b.AuthorId, b.Pages) = any (select 1, 10 from TBook x where x.id = 1 union select 3, 40 from TBook x'
    + ' where x.id = 1) order by b.id');
  Tries('5|', 'select count(*) from TBook b where (:title, 10) in (select x.Title, x.Pages from TBook x)');
  Tries('Il deserto', 'from TBook b where (b.Author, b.Pages) in (select w, 40 from TAuthor w)');
  Tries('La storia', 'from TBook b join b.Author a where (b.Author, 30) = (a, b.Pages)');
  Tries('Calvino, Morante, Buzzati', 'from TAuthor a where (a.id, a.Born) not in (select 4, x.Born from TAuthor x where x.id = 4) order by a.id');
  Tries('Calvino, Morante, Buzzati', 'from TAuthor a where not ((a.id, a.Born) = (4, a.Born)) order by a.id');
  Tries('hql-tuple-size', 'from TBook b where (b.AuthorId, b.Pages) = (1, 2, 3)');
  Tries('hql-tuple-size', 'from TBook b where (b.AuthorId, b.Pages) in ((1, 2), (1, 2, 3))');
  Tries('hql-sub-many', 'from TBook b where (b.AuthorId, b.Pages) in (select x.id from TBook x)');
  Tries('hql-tuple-place', 'from TBook b where (b.AuthorId, b.Pages) = :least');
  Tries('hql-tuple-place', 'from TBook b where (b.AuthorId, b.Pages) > all (select x.AuthorId, x.Pages from TBook x)');
  Tries('hql-tuple-place', 'from TBook b where (b.AuthorId, b.Pages) is null');
  Tries('hql-tuple-place', 'select (b.AuthorId, b.Pages) from TBook b');
  Tries('hql-tuple-place', 'from TBook b where b.id in (1, (2, 3))');
  Tries('hql-type', 'from TBook b where (b.Title, b.Pages) in (select x.Pages, x.Title from TBook x)');
  { NULL is a value like the others }
  Tries('4|', 'select count(*) from TAuthor a where a.Note is distinct from ''x''');
  Tries('4|', 'select count(*) from TAuthor a where a.Note is not distinct from :nothing');
  Tries('0|', 'select count(*) from TAuthor a where not (a.Note is distinct from ''x'')');
  Tries('Calandra', 'from TAuthor a where a.Born is not distinct from (select x.Born from TAuthor x where x.id = 4)');
  Tries('Calvino, Morante, Buzzati', 'from TAuthor a where a.Born is distinct from null order by a.id');
  Tries('Calandra', 'from TAuthor a where null is not distinct from a.Born');
  Tries('Morante, Buzzati, Calandra', 'from TAuthor a where (a.id, a.Note) is distinct from (1, :nothing) order by a.id');
  Tries('Calvino', 'from TAuthor a where (a.id, a.Note) is not distinct from (1, null)');
  Tries('Il deserto, Anonimo', 'from TBook b join TAuthor w on w.Name = ''Calvino'' join TAuthor m on m.id = 2 where b.Author is distinct from w and b.Aut'
    + 'hor is distinct from m order by b.id');
  Tries('hql-type', 'from TAuthor a where a.Name is distinct from 1');
  { group by 1 }
  Tries('0:1|1:2|2:1|3:1|', 'select b.AuthorId, count(*) from TBook b group by 1 order by 1');
  Tries('0:2|1:1|2:2|', 'select b.Pages / :least, count(*) from TBook b group by 1 order by 1');
  Tries('Calvino:2|Morante:1|Buzzati:1|', 'select a, count(b) from TAuthor a join a.Books b group by 1 order by 2 desc, 1');
  Tries('hql-group-position', 'select b.AuthorId, count(*) from TBook b group by 2');
  Tries('hql-group-position', 'select b.AuthorId, count(*) from TBook b group by 3');
  { fetch first }
  Tries('Il barone, Il visconte', 'from TBook b order by b.id fetch first 2 rows only');
  Tries('Il visconte', 'from TBook b order by b.id offset 1 row fetch next 1 row only');
  Tries('hql-syntax', 'from TBook b fetch first 2 rows with ties');
  Tries('hql-syntax', 'from TBook b limit 1 fetch first 2 rows only');
  AssertEquals('', FWrong);
end;

procedure TPasbernateTests.QueryThroughOnSqlite;
begin
  Open(FFolder + '/querythrough.sqlite');
  QueryThrough();
end;

{ The query language: a join whose condition goes through another link. }
procedure TPasbernateTests.QueryThrough;
begin
  SeedBooks();
  Run('insert into pb_favourites (author_id, book_id) values (1, 3)');
  Run('insert into pb_favourites (author_id, book_id) values (1, 4)');
  Run('insert into pb_favourites (author_id, book_id) values (2, 1)');
  Run('insert into pb_favourites (author_id, book_id) values (2, 3)');
  FWrong := '';
  Tries('Il barone:Calvino|Il visconte:Calvino|La storia:null|Il deserto:null|', 'select b.Title, w.Name from TBook b left join TAuthor w on w.id = b.AuthorId and b.Author.Name = ''Calvino'' order by b.id');
  Tries('Il barone:Calvino|Il visconte:Calvino|La storia:null|Il deserto:null|Anonimo:null|', 'select b.Title, w.Name from TBook b left join b.Author a left join TAuthor w on w.id = b.AuthorId and a.Name = ''Calvino'' order by b.id');
  Tries('Calvino:null|Morante:La storia|Buzzati:null|Calandra:null|', 'select a.Name, b.Title from TAuthor a left join a.Books b with b.Author.Name = ''Morante'' order by a.id, b.id');
  Tries('Morante:La storia|', 'select a.Name, b.Title from TAuthor a join a.Books b with b.Author.Name = ''Morante''');
  Tries('Calvino:Il deserto:Buzzati|Morante:null:null|Buzzati:null:null|Calandra:null:null|', 'select a.Name, f.Title, f.Author.Name from TAuthor a left join a.Favourites f with f.Author.Name = ''Buzzati'' order by a.'
    + 'id');
  Tries('Calvino:Il deserto|', 'select a.Name, f.Title from TAuthor a join a.Favourites f with f.Author.Name = ''Buzzati''');
  Tries('Il visconte:Calvino|La storia:Morante|Il deserto:Buzzati|null:Calandra|', 'select b.Title, a.Name from TBook b right join TAuthor a on b.Author.Name = a.Name and b.Pages > 10 order by a.id, b.id');
  Tries('null:1|null:2|La storia:3|null:4|', 'select b.Title, x.id from TBook b right join TBook x on x.id = b.id and x.Author.Name = ''Morante'' order by x.id');
  Tries('Il barone', 'from TBook b join TBook x on x.Author.Name = b.Author.Name and x.Pages > b.Pages');
  Tries('Il barone:Il visconte:Calvino|', 'select b.Title, x.Title, x.Author.Name from TBook b join TBook x on x.Author.Name = b.Author.Name and x.Pages > b.Pages '
    + 'where b.Author.Rating > 4');
  Tries('Calvino', 'from TAuthor a where exists (from TBook b join TBook x on x.Author.Name = b.Author.Name and x.Pages > b.Pages where b.Au'
    + 'thor = a)');
  Tries('Il deserto:1|Il barone:2|La storia:2|', 'select f.Title, a.id from TAuthor a join a.Favourites f with f.Author.id <> a.id or f.Author.Name = ''Morante'' where f.Au'
    + 'thor.Rating > 4 and (a.id, f.id) <> (1, 3) order by a.id, f.id');
  AssertEquals('', FWrong);
end;

procedure TPasbernateTests.ImplicitJoinsOnSqlite;
begin
  Open(FFolder + '/implicitjoins.sqlite');
  ImplicitJoins();
end;

{ The query language: a path through a link is an inner join, wherever it is written, and where it is none. Two
  books have no author: one says 0, one has nothing. }
procedure TPasbernateTests.ImplicitJoins;
begin
  SeedBooks();
  Run('insert into pb_books (id, title, author_id, pages) values (6, ''Apocrifo'', null, 50)');
  Run('insert into pb_favourites (author_id, book_id) values (1, 3)');
  Run('insert into pb_favourites (author_id, book_id) values (1, 5)');
  FWrong := '';
  { where; the other side of an "or" does not bring the row back }
  Tries('Il barone, Il visconte', 'from TBook b where b.Author.Name = ''Calvino'' order by b.id');
  Tries('La storia, Il deserto', 'from TBook b where b.Author.Name = ''Morante'' or b.Pages >= 40 order by b.id');
  Tries('La storia, Il deserto, Apocrifo', 'from TBook b left join b.Author a where a.Name = ''Morante'' or b.Pages >= 40 order by b.id');
  Tries('', 'from TBook b where b.Author.Name is null');
  Tries('Anonimo, Apocrifo', 'from TBook b left join b.Author a where a.Name is null order by b.id');
  Tries('La storia, Il deserto', 'from TBook b where not (b.Author.Name = ''Calvino'') order by b.id');
  Tries('La storia, Il deserto', 'from TBook where Author.Name <> ''Calvino'' order by id');
  Tries('Il barone, Il visconte, La storia, Il deserto', 'from TBook b where coalesce(b.Author.Name, ''?'') <> ''x'' order by b.id');
  { select, order by, group by, having: only there }
  Tries('Il barone:Calvino|Il visconte:Calvino|La storia:Morante|Il deserto:Buzzati|', 'select b.Title, b.Author.Name from TBook b order by b.id');
  Tries('Il deserto, Il barone, Il visconte, La storia', 'from TBook b order by b.Author.Name, b.id');
  Tries('Il deserto, Il barone, Il visconte, La storia', 'select distinct b from TBook b order by b.Author.Name, b.id');
  Tries('4|', 'select count(*) from TBook b order by min(b.Author.Name)');
  Tries('Buzzati:1|Calvino:2|Morante:1|', 'select b.Author.Name, count(*) from TBook b group by b.Author.Name order by 1');
  Tries('1:2|2:1|3:1|', 'select b.AuthorId, count(*) from TBook b group by b.AuthorId having min(b.Author.Rating) > 0 order by 1');
  Tries('4|', 'select sum(case when b.Author.Name = ''x'' then 0 else 1 end) from TBook b');
  Tries('4|', 'select count(b.Author.Name) from TBook b');
  { an object that is selected }
  Tries('Calvino, Calvino, Morante, Buzzati', 'select b.Author from TBook b order by b.id');
  Tries('Il barone:Calvino|Il visconte:Calvino|La storia:Morante|Il deserto:Buzzati|', 'select b, b.Author from TBook b order by b.id');
  { no join: the key, "is null", a comparison of objects, the key of a parameter }
  Tries('Il barone:1|Il visconte:1|La storia:2|Il deserto:3|Anonimo:0|Apocrifo:null|', 'select b.Title, b.Author.id from TBook b order by b.id');
  Tries('La storia, Apocrifo', 'from TBook b where b.Author.id = 2 or b.Pages = 50 order by b.id');
  Tries('Apocrifo', 'from TBook b where b.Author.id is null');
  Tries('Apocrifo', 'from TBook b where b.Author is null');
  Tries('La storia, Il deserto, Anonimo', 'from TBook b where b.Author is not null and b.id > 2 order by b.id');
  Tries('Il barone, Il visconte, Apocrifo', 'from TBook b where b.Author = :cut or b.Pages = 50 order by b.id');
  Tries('Il barone, Apocrifo', 'from TBook b where b.Author in (:cut, 77) and b.Pages < 15 or b.Pages = 50 order by b.id');
  Tries('Il barone, Apocrifo', 'from TBook b where exists (from TAuthor a where b.Author = a and a.id = 1) and b.Pages < 15 or b.Pages = 50 order by b.id');
  { an object counted, in the order, in a group that is not selected: no row is lost }
  Tries('4:3:6|', 'select count(b.Author), count(distinct b.Author), count(*) from TBook b');
  Tries('Il deserto, La storia, Il barone, Il visconte, Anonimo, Apocrifo', 'from TBook b order by b.Author desc nulls last, b.id');
  Tries('2|2|1|1|', 'select count(*) from TBook b group by b.Author order by 1 desc');
  Tries('2|1|1|', 'select count(*) from TBook b group by b.Author having min(b.Author.Rating) > 0 order by 1 desc');
  { one and the same join, whoever asks first: the one that loses rows wins }
  Tries('4:4|', 'select count(b.Author), count(b.Author.Name) from TBook b');
  Tries('Calvino:2|Morante:1|Buzzati:1|', 'select b.Author.Name, count(*) from TBook b group by b.Author order by b.Author');
  Tries('Calvino:2|Morante:1|Buzzati:1|', 'select b.Author, count(b.Author) from TBook b group by b.Author order by b.Author');
  { the lists of an object that is not there are empty, and the row stays }
  Tries('2|2|1|1|0|0|', 'select size(b.Author.Books) from TBook b order by b.id');
  Tries('Anonimo, Apocrifo', 'from TBook b where b.Author.Books is empty order by b.id');
  Tries('Il barone, Il visconte, Apocrifo', 'from TBook b where b.Author.Favourites is not empty or b.Pages = 50 order by b.id');
  { beside a join written in the query: an inner one is the same join, a left one is another }
  Tries('Il barone:Calvino|Il visconte:Calvino|La storia:Morante|Il deserto:Buzzati|', 'select b.Title, b.Author.Name from TBook b join b.Author a order by b.id');
  Tries('Il barone:Calvino|Il visconte:Calvino|La storia:Morante|Il deserto:Buzzati|', 'select b.Title, a.Name from TBook b left join b.Author a order by b.Author.id, b.Author.Rating, b.id');
  Tries('Il barone, Il visconte, La storia, Il deserto', 'from TBook b left join fetch b.Author order by b.Author.id, b.Author.Name, b.id');
  Tries('Il deserto, Il barone, Il visconte, La storia, Anonimo, Apocrifo', 'from TBook b left join fetch b.Author a order by a.Name nulls last, b.id');
  Tries('Calvino:La storia|', 'select a.Name, f.Title from TAuthor a left join a.Favourites f where a.id = 1 and f.Author.Name = ''x'' or a.id = 1 order by f.Title nulls first');
  { the joins written in the query go through a link in their own way }
  Tries('Il barone:2|Il visconte:2|La storia:1|Il deserto:1|Anonimo:0|Apocrifo:0|', 'select b.Title, count(x) from TBook b left join b.Author.Books x group by b.id, b.Title order by b.id');
  Tries('Il barone:2|Il visconte:2|La storia:1|Il deserto:1|', 'select b.Title, count(x) from TBook b join b.Author.Books x group by b.id, b.Title order by b.id');
  { inside a subquery the rows lost are those of the subquery }
  Tries('Il barone, Il visconte, Apocrifo', 'from TBook b where exists (select a.id from TAuthor a where a.Name = b.Author.Name and a.Rating = 4.5) or b.Pages = 50 order by b.id');
  Tries('Calvino', 'from TAuthor a where a.id = 1 and exists (select f.Author.Name from a.Favourites f)');
  Tries('', 'from TAuthor a where exists (select f.Author.Name from a.Favourites f where f.Pages = 5)');
  Tries('Calvino', 'from TAuthor a where exists (select f.Author.id from a.Favourites f where f.Pages = 5)');
  Tries('4:6|', 'select (select count(x.Author.Name) from TBook x), (select count(*) from TBook x) from TAuthor a where a.id = 1');
  Tries('Calvino', 'from TAuthor a where a.Name not in (select b.Author.Name from TBook b where b.id > 2)'
    + ' and a.Rating > 4');
  { queries put together }
  Tries('Buzzati|Calvino|Morante|', 'select b.Author.Name from TBook b union select b.Author.Name from TBook b where b.Pages > 20 order by 1');
  { the criteria of the DAO do the same (see CriteriaJoins) }
  AssertEquals('', FWrong);
  AssertEquals('', Shown(TOrmExample.Create(nil).WhereNull('Author.Name').OrderBy('Title')));
  AssertEquals(4, Int(FBooks.CountFiltered(TOrmExample.Create(nil).OrderBy('Author.Name'))));
  AssertEquals('La storia, Il deserto', Shown(TOrmExample.Create(nil).AnyOf(
    TOrmExample.Create(nil).WhereText('Author.Name', ocEqual, 'Morante').WhereInteger('Pages', ocGreaterOrEqual, 40)).OrderBy('Id')));
  { how many: Count, List and the pages agree }
  AssertEquals(4, Int(FBooks.CreateQuery('from TBook b order by b.Author.Name').Count()));
  AssertEquals(4, Int(FBooks.CreateQuery('select distinct b from TBook b order by b.Author.Name').Count()));
  AssertEquals(6, Int(FBooks.CreateQuery('from TBook b order by b.Author').Count()));
  AssertEquals(4, Int(FBooks.CreateQuery('from TBook b order by b.Author.Name || :end').SetText('end', 'x').Count()));
  AssertEquals('La storia', Shelf(FBooks.CreateQuery('from TBook b order by b.Author.Name, b.id').SetFirst(3)));
  { rows that change: those with no author are left alone, by what is written and by the condition }
  AssertEquals(4, Changed('update TBook b set b.Pages = b.Pages + b.Author.id where b.Author.Name <> ''x'' or b.Pages >= 5'));
  AssertEquals('Il barone:11:1|Il visconte:21:1|La storia:32:2|Il deserto:43:3|Anonimo:5:0|Apocrifo:50:null|', BooksNow());
  AssertEquals(4, Changed('update TBook b set b.Title = b.Author.Name, b.Pages = b.id'));
  AssertEquals('Calvino:1:1|Calvino:2:1|Morante:3:2|Buzzati:4:3|Anonimo:5:0|Apocrifo:50:null|', BooksNow());
  AssertEquals(0, Changed('delete from TBook b where b.Author.Name is null'));
  AssertEquals(1, Changed('delete from TBook b where b.Author.Name = ''Buzzati'' or b.Pages >= 5'));
  { no join, no row left alone }
  AssertEquals(2, Changed('update TBook b set b.Pages = 7 where b.Author.Books is empty'));
  AssertEquals(1, Changed('update TBook b set b.Pages = 8 where b.Author is null'));
  AssertEquals(1, Changed('delete from TBook b where b.Author.id = 2 or b.Author.id = 77'));
  AssertEquals('Calvino:1:1|Calvino:2:1|Anonimo:7:0|Apocrifo:8:null|', BooksNow());
end;

procedure TBooksByAuthorDao.DefaultOrder(Into: TOrmExample);
begin
  if Keep then
    Into.LeftJoin('Author');
  Into.OrderBy('Author.Name');
end;

function TPasbernateTests.Agreed(Example: TOrmExample): string;
var
  Found, Page: TList<TObject>;
  Offset: Int;
begin
  Result := Shown(Example);
  Found := TList<TObject>.Create();
  for Offset := 0 to 3 do
  begin
    Page := TList<TObject>.Create();
    FBooks.FindSome(Example, Offset * 2, 2, Page);
    Found.AddRange(Page);
  end;
  if Names(Found) <> Result then
    Result := Result + ' but in pages ' + Names(Found);
  if Int(FBooks.CountFiltered(Example)) <> Found.Count then
    Result := Result + ' but counted ' + IntToStr(FBooks.CountFiltered(Example));
end;

function TPasbernateTests.Grouped(Example: TOrmExample; const PropertyName: string): string;
var
  Counts: TList<TOrmCount>;
  Index: Int;
begin
  Counts := TList<TOrmCount>.Create();
  FBooks.CountBy(Example, PropertyName, Counts);
  Result := '';
  for Index := 0 to Counts.Count - 1 do
    if Counts[Index].IsNull then
      Result := Result + 'none:' + IntToStr(Counts[Index].Count) + '|'
    else
      Result := Result + Counts[Index].Text() + ':' + IntToStr(Counts[Index].Count) + '|';
end;

procedure TPasbernateTests.CriteriaJoinsOnSqlite;
begin
  Open(FFolder + '/criteriajoins.sqlite');
  CriteriaJoins();
end;

{ The criteria of the DAO: a name through a link is an inner join, as in the query language, and LeftJoin keeps the
  rows. Two books have no author: one says 0, one has nothing. }
procedure TPasbernateTests.CriteriaJoins;
const
  WithAuthor = 'Il barone, Il visconte, La storia, Il deserto';
var
  Sample, First: TBook;
  Found: TList<TObject>;
  Sorted: TBooksByAuthorDao;
  Kept: string;
begin
  SeedBooks();
  Run('insert into pb_books (id, title, author_id, pages) values (6, ''Apocrifo'', null, 50)');
  { ---- the row is lost: by a criterion, by the order alone, by one side of an "or" ---- }
  AssertEquals('La storia, Il deserto', Agreed(TOrmExample.Create(nil).WhereText('Author.Name', ocNotEqual, 'Calvino').OrderBy('Id')));
  AssertEquals('', Agreed(TOrmExample.Create(nil).WhereNull('Author.Name')));
  AssertEquals('Il deserto, Il barone, Il visconte, La storia', Agreed(TOrmExample.Create(nil).OrderBy('Author.Name').OrderBy('Id')));
  AssertEquals('La storia, Il visconte, Il barone, Il deserto',
    Agreed(TOrmExample.Create(nil).OrderByDescending('Author.Name').OrderByDescending('Id')));
  AssertEquals('La storia, Il deserto', Agreed(TOrmExample.Create(nil)
    .AnyOf(TOrmExample.Create(nil).WhereText('Author.Name', ocEqual, 'Morante').WhereInteger('Pages', ocGreaterOrEqual, 40)).OrderBy('Id')));
  { ---- LeftJoin: it stays, and what it has not is NULL ---- }
  AssertEquals('Anonimo, Apocrifo', Agreed(TOrmExample.Create(nil).LeftJoin('Author').WhereNull('Author.Name').OrderBy('Id')));
  AssertEquals('La storia, Il deserto, Apocrifo', Agreed(TOrmExample.Create(nil).LeftJoin('author')
    .AnyOf(TOrmExample.Create(nil).WhereText('Author.Name', ocEqual, 'Morante').WhereInteger('Pages', ocGreaterOrEqual, 40)).OrderBy('Id')));
  { where the rows with nothing go is up to the database }
  if FDatabase.Dialect('main') = odPostgres then
    Kept := 'Il deserto, Il barone, Il visconte, La storia, Anonimo, Apocrifo'
  else
    Kept := 'Anonimo, Apocrifo, Il deserto, Il barone, Il visconte, La storia';
  AssertEquals(Kept, Agreed(TOrmExample.Create(nil).LeftJoin('Author').OrderBy('Author.Name').OrderBy('Id')));
  { wherever it is written, and alone it changes nothing }
  AssertEquals(Kept, Agreed(TOrmExample.Create(nil).OrderBy('Author.Name').OrderBy('Id').LeftJoin('Author')));
  AssertEquals(WithAuthor + ', Anonimo, Apocrifo', Agreed(TOrmExample.Create(nil).LeftJoin('Author').OrderBy('Id')));
  { ---- no join: the key, and the link itself ---- }
  AssertEquals('La storia, Apocrifo', Agreed(TOrmExample.Create(nil)
    .AnyOf(TOrmExample.Create(nil).WhereInteger('Author.Id', ocEqual, 2).WhereInteger('Pages', ocEqual, 50)).OrderBy('Id')));
  AssertEquals('La storia, Apocrifo', Agreed(TOrmExample.Create(nil)
    .AnyOf(TOrmExample.Create(nil).WhereInteger('Author', ocEqual, 2).WhereInteger('Pages', ocEqual, 50)).OrderBy('Id')));
  AssertEquals('Apocrifo', Agreed(TOrmExample.Create(nil).WhereNull('Author.Id')));
  AssertEquals('Apocrifo', Agreed(TOrmExample.Create(nil).WhereNull('Author')));
  AssertEquals(WithAuthor + ', Anonimo', Agreed(TOrmExample.Create(nil).WhereNotNull('Author').OrderBy('Id')));
  { an author that is not there: with a join it would be lost }
  AssertEquals('Anonimo', Agreed(TOrmExample.Create(nil).WhereInteger('Author.Id', ocEqual, 0)));
  AssertEquals(6, Int(FBooks.CountFiltered(TOrmExample.Create(nil).OrderBy('Author.Id'))));
  AssertEquals(6, Int(FBooks.CountFiltered(TOrmExample.Create(nil).OrderBy('Author'))));
  AssertEquals('Il deserto, La storia, Il barone, Il visconte',
    Agreed(TOrmExample.Create(nil).WhereInteger('Author', ocGreater, 0).OrderByDescending('Author').OrderBy('Id')));
  { ---- Fetch loses nothing; with a name through the same link it is that join, in whatever order they are written ---- }
  AssertEquals(WithAuthor + ', Anonimo, Apocrifo', Agreed(TOrmExample.Create(nil).Fetch('Author').OrderBy('Id')));
  AssertEquals('Il deserto, Il barone, Il visconte, La storia', Agreed(TOrmExample.Create(nil).Fetch('Author').OrderBy('Author.Name').OrderBy('Id')));
  AssertEquals(Kept, Agreed(TOrmExample.Create(nil).Fetch('Author').LeftJoin('Author').OrderBy('Author.Name').OrderBy('Id')));
  Found := TList<TObject>.Create();
  FBooks.Query(TOrmExample.Create(nil).Fetch('Author').LeftJoin('Author')
    .AnyOf(TOrmExample.Create(nil).WhereNull('Author.Name').WhereText('Author.Name', ocEqual, 'Buzzati')).OrderBy('Id'), Found);
  AssertEquals('Il deserto, Anonimo, Apocrifo', Names(Found));
  AssertEquals('Buzzati', TBook(Found[0]).Author.Name);
  AssertTrue(TBook(Found[1]).Author = nil);
  { ---- a paged table: the order comes from outside, and its total with it ---- }
  Found := TList<TObject>.Create();
  FBooks.FindSorted(nil, 'Author.Name', True, 0, 10, Found);
  AssertEquals('La storia, Il barone, Il visconte, Il deserto', Names(Found));
  AssertEquals(4, Int(FBooks.CountSorted(nil, 'Author.Name')));
  AssertEquals(6, Int(FBooks.CountSorted(nil, 'Title')));
  AssertEquals(6, Int(FBooks.CountSorted(nil, '')));
  AssertEquals(6, Int(FBooks.CountSorted(nil, 'Author')));
  Found := TList<TObject>.Create();
  FBooks.FindSorted(TOrmExample.Create(nil).LeftJoin('Author').Fetch('Author'), 'Author.Name', False, 0, 10, Found);
  AssertEquals(Kept, Names(Found));
  AssertEquals(6, Int(FBooks.CountSorted(TOrmExample.Create(nil).LeftJoin('Author').Fetch('Author'), 'Author.Name')));
  { ---- counts for each value, and sums ---- }
  AssertEquals('Buzzati:1|Calvino:2|Morante:1|', Grouped(nil, 'Author.Name'));
  AssertEquals('none:2|Buzzati:1|Calvino:2|Morante:1|', Grouped(TOrmExample.Create(nil).LeftJoin('Author'), 'Author.Name'));
  AssertEquals('none:1|0:1|1:2|2:1|3:1|', Grouped(nil, 'Author.Id'));
  AssertEquals('none:2|1:2|2:1|3:1|', Grouped(nil, 'Author'));
  AssertEquals(155, Int(FBooks.SumOf(nil, 'Pages')));
  AssertEquals(70, Int(FBooks.SumOf(TOrmExample.Create(nil).WhereText('Author.Name', ocNotEqual, 'Calvino'), 'Pages')));
  AssertEquals(125, Int(FBooks.SumOf(TOrmExample.Create(nil).LeftJoin('Author')
    .AnyOf(TOrmExample.Create(nil).WhereText('Author.Name', ocNotEqual, 'Calvino').WhereNull('Author.Name')), 'Pages')));
  { the rows are those of the example, its order included }
  AssertEquals(100, Int(FBooks.SumOf(TOrmExample.Create(nil).OrderBy('Author.Name'), 'Pages')));
  AssertEquals(155, Int(FBooks.SumOf(TOrmExample.Create(nil).LeftJoin('Author').OrderBy('Author.Name'), 'Pages')));
  { ---- the order of the DAO itself, for who asks for none ---- }
  Sorted := TBooksByAuthorDao.Create(FDatabase);
  Found := TList<TObject>.Create();
  Sorted.FindFiltered(nil, Found);
  AssertEquals('Il deserto, Il barone, Il visconte, La storia', Names(Found));
  AssertEquals(4, Int(Sorted.CountFiltered(nil)));
  AssertEquals(6, Int(Sorted.CountFiltered(TOrmExample.Create(nil).OrderBy('Title'))));
  AssertEquals(6, Int(Sorted.CountFiltered(TOrmExample.Create(nil).LeftJoin('Author'))));
  Sorted.Keep := True;
  Found := TList<TObject>.Create();
  Sorted.FindFiltered(nil, Found);
  AssertEquals(Kept, Names(Found));
  AssertEquals(6, Int(Sorted.CountFiltered(nil)));
  { it speaks for its order, not for the criteria of the caller }
  AssertEquals(0, Int(Sorted.CountFiltered(TOrmExample.Create(nil).WhereNull('Author.Name'))));
  { ---- a sample: its columns only. The linked object in it is not looked at, the column of the link is ---- }
  Sample := TBook.Create();
  Sample.Author := TAuthor(FAuthors.Find(2));
  AssertEquals(6, Int(FBooks.CountFiltered(TOrmExample.Create(Sample))));
  Sample.AuthorId := 1;
  AssertEquals('Il barone, Il visconte', Agreed(TOrmExample.Create(Sample).OrderBy('Id')));
  { the first, and none }
  First := TBook.Create();
  AssertTrue(FBooks.FindFirst(TOrmExample.Create(nil).OrderBy('Author.Name'), First));
  AssertEquals('Il deserto', First.Title);
  AssertFalse(FBooks.FindFirst(TOrmExample.Create(nil).WhereInteger('Pages', ocEqual, 50).OrderBy('Author.Name'), First));
  AssertTrue(FBooks.QueryFirst(TOrmExample.Create(nil).WhereInteger('Pages', ocEqual, 50).OrderBy('Author.Name')) = nil);
  { ---- what is refused ---- }
  AssertEquals('path-no-link: TBookDao: LeftJoin: «Title»: the class TBook has no linked object «Title» (declare it with Reference)',
    BookFault(TOrmExample.Create(nil).LeftJoin('Title')));
  AssertEquals('path-through-list: TBookDao: LeftJoin: «Author.Books» goes through the list «Books»: only a linked object (Reference) can be crossed',
    BookFault(TOrmExample.Create(nil).LeftJoin('Author.Books')));
  AssertEquals('group-only-criteria', Copy(BookFault(TOrmExample.Create(nil).AnyOf(TOrmExample.Create(nil).LeftJoin('Author'))), 0, 19));
  AssertEquals('no-column-for: TBookDao: criterion: the class TAuthor has no column for the property «Books»',
    BookFault(TOrmExample.Create(nil).WhereNull('Author.Books')));
end;

procedure TPasbernateTests.QueryTogetherOnSqlite;
begin
  Open(FFolder + '/querytogether.sqlite');
  QueryTogether();
end;

{ The query language: what the tests above try alone, together. }
procedure TPasbernateTests.QueryTogether;
var
  Found: TList<TObject>;
begin
  SeedBooks();
  Run('insert into pb_favourites (author_id, book_id) values (1, 3)');
  Run('insert into pb_favourites (author_id, book_id) values (1, 4)');
  Run('insert into pb_favourites (author_id, book_id) values (2, 1)');
  Run('insert into pb_favourites (author_id, book_id) values (2, 3)');
  FWrong := '';
  Tries('0|1|', 'select true from TBook b where b.id = 1 union select false from TBook b where b.id = 1 order by 1');
  Tries('null|', 'select :nothing from TBook b where b.id = 1 union select :nothing from TBook b where b.id = 2');
  Tries('2|', 'select count(*) from TAuthor a where a.Born in (select local date from TBook b union select x.Born from TAuthor x where '
    + 'x.id < 3)');
  Tries('Il barone, Il visconte, La storia, Il deserto', 'from TBook b where b.Author in (select x.Author from TBook x where x.id = 1 union select w from TAuthor w) order by b.id');
  Tries('hql-type', 'from TBook b where b.Author in (select x.Author from TBook x union select x from TBook x)');
  Tries('Calvino, Morante, Buzzati', 'from TAuthor a where exists (from a.Books b union from a.Favourites f) order by a.id');
  Tries('Calvino, Morante, Buzzati', 'from TAuthor a where exists ((from a.Books b order by b.id limit 1) union (from a.Favourites f limit 1)) order by a.id');
  Tries('Calvino, Morante, Buzzati', 'from TAuthor a where a.id in (select b.AuthorId from TBook b where b.AuthorId > 0 union select w.id from TAuthor w where'
    + ' w.id = 4 order by 1 nulls last limit 3) order by a.id');
  Tries('Anonimo', 'from TBook b where not (b.Pages > any (select x.Pages from TBook x where x.id = 1 union select :least from TBook x where'
    + ' x.id = 1)) and b.id <> 1');
  Tries('Calandra', 'from TAuthor a where a.id in (select distinct w.id from TAuthor w order by w.id desc limit 1)');
  Tries('Il visconte, La storia, Il deserto', 'from TBook b where b.id in (select l.id from TLongBook l union all select l.id from TLongBook l) order by b.id');
  Tries('Calvino:2|Morante:1|Buzzati:1|', 'select b.Author, (select count(*) from b.Author.Books x) from TBook b where b.AuthorId > 0 group by b.Author order by 1');
  Tries('Il barone:Calvino|', 'select b.Title, a.Name from TBook b join TBook x on x.Author.Name = b.Author.Name and x.Pages > b.Pages join TAuthor a o'
    + 'n a.Name = x.Author.Name');
  Tries('Calvino', 'from TAuthor a where (a.Active, a.id) = (true, 1)');
  Tries('Calvino, Morante', 'from TAuthor a where (a.Active, a.id) in (select x.Active, x.id from TAuthor x where x.id < 3) order by a.id');
  Tries('Calvino, Morante', 'from TAuthor a where (a.Rating, a.Born) in (select x.Rating, x.Born from TAuthor x where x.id < 3 union select 4, x.Born'
    + ' from TAuthor x) order by a.id');
  Tries('Calvino', 'from TAuthor a where a.id = (select w.id from TAuthor w intersect select b.AuthorId from TBook b where b.id = 1)');
  Tries('hql-alias-twice', 'from TAuthor a where exists (from a.Books b join b.Author b)');
  Tries('hql-sub-one', 'from TAuthor a where a.id in (from a.Books b)');
  if FOnMysql then
    Tries('hql-sub-limit', 'from TAuthor a where exists (from a.Books b union from a.Favourites f order by 1 nulls last limit 1)')
  else
    Tries('Calvino, Morante, Buzzati', 'from TAuthor a where exists (from a.Books b union from a.Favourites f order by 1 nulls last limit 1) order by a.id');
  AssertEquals('', FWrong);
  { an assignment }
  AssertEquals(1, Changed('update TBook b set b.Pages = (select x.Pages from TBook x union select 7 from TBook x order by 1 desc limit 1) where b.id = 5'));
  AssertEquals(40, Int(Number('select pages from pb_books where id = 5')));
  { keys that are texts }
  FCountries.Save(Country('IT', 'Italia', 'home'));
  FCountries.Save(Country('FR', 'Francia', 'eu'));
  AssertTrue(FCities.Save(City('Roma', 'IT')) > 0);
  AssertTrue(FCities.Save(City('Milano', 'IT')) > 0);
  AssertTrue(FCities.Save(City('Lione', 'FR')) > 0);
  Run('insert into pb_twins (country_code, city_id) values (''IT'', 3)');
  AssertEquals('FR:1:3:null|IT:2:2:3|', Table(FCountries.CreateQuery(
    'select c.Code, (select count(*) from c.Cities x), max(elements(c.Cities)), (select min(t.id) from c.Twins t) from TCountry c order by c.Code')));
  AssertEquals('FR|IT|', Table(FCities.CreateQuery('select c.Country.id from TCity c union select k.Code from TCountry k order by 1')));
  Found := TList<TObject>.Create();
  FCountries.CreateQuery('from TCountry c where c.Code = ''IT'' union select x.Country from TCity x').List(Found);
  AssertEquals(2, Found.Count);
  AssertEquals('Francia', TCountry(Found[0]).Name);
  { a computed property, with a parameter of the unit of work, in objects put together }
  GFormula := '{alias}.pages * :factor';
  OrmMappingsChanged();
  NewUnitOfWork();
  FBooks.FormulaInteger('factor', 3);
  Found := TList<TObject>.Create();
  FBooks.CreateQuery('from TBook b where b.id = 1 union from TBook b where b.id = 2 order by b.Weight desc').List(Found);
  AssertEquals('Il visconte, Il barone', Names(Found));
  AssertEquals(60, Int(TBook(Found[0]).Weight));
  GFormula := '';
  OrmMappingsChanged();
  NewUnitOfWork();
end;

procedure TPasbernateTests.QueryLanguageOnSqlite;
begin
  Open(FFolder + '/query.sqlite');
  QueryLanguage();
end;

procedure TPasbernateTests.OnPostgres;
begin
  OnServer(DbEnvironment('PASBERNATE_TEST_PG'));
end;

procedure TPasbernateTests.OnMariaDb;
begin
  OnServer(DbEnvironment('PASBERNATE_TEST_MYSQL'));
end;

procedure TPasbernateTests.OnMysql;
begin
  OnServer(DbEnvironment('PASBERNATE_TEST_MYSQL8'));
end;

initialization
  GRegistry := TTestRegistry.Create();
  GRegistry.Authors := TAuthorClass.Create();
  GRegistry.Books := TBookClass.Create();
  GRegistry.LongBooks := TLongBookClass.Create();
  GRegistry.Countries := TCountryClass.Create();
  GRegistry.Cities := TCityClass.Create();
  OrmUseRegistry(GRegistry);
  RegisterTest(TPasbernateTests);

end.
