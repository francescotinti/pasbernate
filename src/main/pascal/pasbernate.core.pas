(* A generic DAO: the usual operations on a class that is stored in a table, without writing
   the SQL. The design is that of the base DAO of Spring's Hibernate support (one DAO per entity,
   which inherits find, list, save, update, delete); here the mapping is done by this unit, and
   the class declares it with its Mapping method or the host declares it (pasbernate.mapping.pas).

     TCategoryDao = class(TOrmDao)
     protected
       function NewEntity: TObject; override;      // Result := TCategory.Create();
     end;

   The SQL is composed here: table and column names come from the mapping and are accepted
   only if they are simple names (OrmIsSqlName); values are always parameters.

   A NULL column is read as zero or empty text (a Pascal property is never "null"), and is
   written back that way, unless the mapping says EmptyIsNull for that property.

   Associations (a linked object, a list of linked objects) are declared in the mapping and are
   loaded only when the DAO is asked to (LoadReference, LoadChildren): reading a row reads no
   other row. Saving an object does not save its linked objects.

   Two ways of reading. Get, Load, FindFiltered and the other classic ones give detached objects:
   two Gets give two objects, and nobody remembers them. Find, Require, Query and QueryFirst give
   objects managed by the entity session (TOrmIdentityMap, Hibernate's Session): within a unit of
   work (e.g. a web request) the same row is the same object, for all the DAOs working on the
   same database session. The session lives as long as the unit of work and never passes to
   another one.

   For each managed object the session remembers how it was when it was read: Flush writes what
   has changed since then, and only the changed columns. Writing happens when asked (Flush) and
   at the end of InTransaction, before the commit; never by itself at the end of the unit of
   work. Inside a transaction a query for managed objects first writes what is pending, so that
   it can be found.

   What is missing: no lazy loading. *)
unit pasbernate.core;

interface

uses
  SysUtils, StrUtils, Generics.Collections, DateUtils, basedb.lock, pasbernate.faults, pasbernate.mapping, pasbernate.meta, pasbernate.hql, pasbernate.functions;

type

  { A property and its column. }
  TOrmColumn = class
  public
    Prop: TOrmProperty;
    Column: string;
    { zero, empty text and false are written as NULL }
    EmptyIsNull: Boolean;
    { a Boolean stored as text: the two texts ('' and '' if it is stored as a number) }
    TrueText, FalseText: string;
    { a computed property: the SQL the database computes it from ('' for a real column). It is
      read under the name in Column and never written. }
    Formula: string;
    { for the schema only: the length of a text (0 if none is declared), the constraints }
    MaxLength: Int;
    NotNull, Unique: Boolean;
    { 'TBook.Title': how messages call it, composed once }
    Title: string;
  end;

  { An association of the class: the object or list property, and the link. }
  TOrmLink = class
  public
    Nested: TOrmNested;
    By, OrderBy: string;
    IsList: Boolean;
    { many to many: the table in the middle and its two columns ('' otherwise) }
    Through, OwnColumn, OtherColumn: string;
    { '' (nothing), 'save' (what the session writes for the object it also writes for the linked
      objects), 'all' (in addition, deleting the object deletes the linked objects of a list) }
    Cascade: string;
    { an item removed from the list is a row to delete }
    Orphans: Boolean;
    { for the schema only: the column of the link (or the two of the table in the middle) has a foreign key }
    ForeignKey: Boolean;
  end;

  { The mapping of a class, checked and put in order: what is needed to compose the SQL. }
  TOrmPlan = class
  public
    Links: TList<TOrmLink>;
    { nil if the class has no column for that property; case-insensitive }
    function ColumnOf(const PropertyName: string): TOrmColumn;
    function LinkOf(const PropertyName: string): TOrmLink;
  public
    TypeName, Table, Database: string;
    Key: TOrmColumn;
    { the column that counts the writes of the row (optimistic locking); nil if none is declared }
    Version: TOrmColumn;
    { the queries with a name, read: the names in lowercase and the trees, in the same order }
    QueryNames: TList<String>;
    Queries: TList<THqlStatement>;
    { rows of this class are only read: every write is refused, and the session never writes them }
    ReadOnly: Boolean;
    { the fixed filter of the class, as SQL kept like a formula ('' if there is none) }
    Where: string;
    { all of them, key included, in the order of the properties of the class }
    Columns: TList<TOrmColumn>;
    { 'id, name, price_cents' }
    function ColumnList: string;
  end;

  { How a property is compared with a value, in the criteria added to an example. }
  TOrmCompare = (ocEqual, ocNotEqual, ocLess, ocLessOrEqual, ocGreater, ocGreaterOrEqual, ocContains, ocStartsWith,
    ocIsNull, ocIsNotNull);

  TOrmCriterion = class
  public
    PropertyName: string;
    Compare: TOrmCompare;
    { the type the property must have, and the value }
    Kind: TOrmKind;
    Value: TOrmValue;
  end;

  TOrmOrder = class
  public
    PropertyName: string;
    Descending: Boolean;
  end;

  (* A query by example: an object of the class holding the values searched for, and how to search.
     The properties of the example that have a value become conditions, all to be satisfied; zero,
     empty text, false and a date never assigned mean "this property does not count" (Pascal has
     no "null" to say so): to search for zero or false themselves, add a criterion (WhereInteger,
     WhereBoolean). Times (TTime) and instants never act as an example.
     If the example has the key, only the key counts.

       Example := TOrmExample.Create(Sample).Contains().IgnoreCase().OrderBy('Name');

     The methods return the example itself, so that they can be chained. A wrong property name
     is reported by the DAO when it searches (EOrmMapping). *)
  TOrmExample = class
  private
    FSample: TObject;
    FContains, FStartsWith, FIgnoreCase: Boolean;
    FExcluded: TList<String>;
    FCriteria: TList<TOrmCriterion>;
    FOrders: TList<TOrmOrder>;
    FFetches, FLeftJoins: TList<String>;
    FGroups: TList<TOrmExample>;
    function Add(const PropertyName: string; Compare: TOrmCompare; Kind: TOrmKind; const Value: TOrmValue): TOrmExample;
  public
    { Sample may be nil: only the added criteria apply. }
    constructor Create(Sample: TObject);
    { The texts of the example are searched inside the column ("contains"), or at its start, not as equal. }
    function Contains: TOrmExample;
    function StartsWith: TOrmExample;
    { Texts are compared case-insensitively (those of the added criteria too). }
    function IgnoreCase: TOrmExample;
    { A property of the example that must not act as a condition. }
    function Exclude(const PropertyName: string): TOrmExample;
    { Extra criteria, beyond what the example says. A name with dots goes through linked objects (Reference):
      'Author.Name', 'Author.Country.Name'. As in Hibernate, and by the same rule as the query language, that is
      an inner join: a row with no linked object is not among the results, in a group of alternatives and in
      OrderBy too, unless LeftJoin says to keep it. 'Author.Id', and 'Author' alone (its key: WhereNull('Author')),
      need no join and lose no row. }
    function WhereInteger(const PropertyName: string; Compare: TOrmCompare; Value: Int64): TOrmExample;
    function WhereText(const PropertyName: string; Compare: TOrmCompare; const Value: string): TOrmExample;
    function WhereFloat(const PropertyName: string; Compare: TOrmCompare; Value: Float64): TOrmExample;
    function WhereBoolean(const PropertyName: string; Value: Boolean): TOrmExample;
    function WhereDate(const PropertyName: string; Compare: TOrmCompare; const Value: TDate): TOrmExample;
    function WhereDateTime(const PropertyName: string; Compare: TOrmCompare; const Value: TDateTime): TOrmExample;
    function WhereNull(const PropertyName: string): TOrmExample;
    function WhereNotNull(const PropertyName: string): TOrmExample;
    { The order: several calls, several sort keys. The key of the table always goes last, so that
      paged results do not swap rows. }
    function OrderBy(const PropertyName: string): TOrmExample;
    function OrderByDescending(const PropertyName: string): TOrmExample;
    { A linked object (Reference) to read together with each row, in the same statement: the
      table is joined and the property is filled. Hibernate's join fetch. By itself it loses no row (a left
      join): who has no linked object comes with nil. }
    function Fetch(const LinkName: string): TOrmExample;
    { The rows with no such linked object stay: every name of this example that goes through it (criteria, groups,
      order, what is counted or summed) uses a left join, as with root.join("author", JoinType.LEFT) in Hibernate
      and "left join b.Author" in the query language. What it has is then NULL. 'Author.Country' keeps the rows
      without the author and those without the country. It reads nothing by itself (that is Fetch), and changes
      nothing if no name goes through the link. }
    function LeftJoin(const LinkPath: string): TOrmExample;
    function LeftJoins: TList<String>;
    function Fetches: TList<String>;
    { A group of alternatives: at least one of the criteria of Alternatives must hold ("or"); the
      group as a whole is one more condition, in "and" with the rest. Alternatives carries criteria
      only (and IgnoreCase, for its own texts; LeftJoin goes on the example around it); with no criteria it adds
      no condition. }
    function AnyOf(Alternatives: TOrmExample): TOrmExample;
    function Groups: TList<TOrmExample>;
    { True if a criterion, here or in a group, goes through a link. }
    function NamesLinks: Boolean;
    function Sample: TObject;
    function IsContains: Boolean;
    function IsStartsWith: Boolean;
    function IsIgnoreCase: Boolean;
    function IsExcluded(const PropertyName: string): Boolean;
    function Criteria: TList<TOrmCriterion>;
    function Orders: TList<TOrmOrder>;
  end;

  { One row of CountBy: a value of the property (IsNull: the rows where it has none) and how many
    rows have it. }
  TOrmCount = class
  public
    IsNull: Boolean;
    Kind: TOrmKind;
    Value: TOrmValue;
    Count: Int64;
    { in a row of a written query: an object was selected here. Entity is the object, nil if there is
      none; Value is its key }
    IsObject: Boolean;
    Entity: TObject;
    { The value as a text: a number in digits, a date as 2026-12-26, true and false as 1 and 0;
      '' when IsNull. }
    function Text: string;
  end;

  { A value to bind to a parameter of the composed statement. }
  TOrmBound = class
  public
    Param, What: string;
    Kind: TOrmKind;
    Value: TOrmValue;
    { a parameter of a written query given with SetNull; or a list of values, of numbers or of texts
      (the one that is not nil) }
    IsNull: Boolean;
    Integers: TList<Int>;
    Texts: TList<String>;
    { where a value of a written query comes from: the name of its parameter, or the value as written }
    Origin: string;
    function IsList: Boolean;
  end;

  TOrmHql = class;
  THqlTable = class;

  { What a name is asked for: a condition, an order, a grouping, a sum. }
  TOrmUse = (ouCriterion, ouOrder, ouGroup, ouSum);

  { Where a property named in a criterion or in an order is: the column, its name as the
    statement writes it (with the alias, when the query joins) and the class it belongs to. }
  TOrmTarget = class
  public
    Column: TOrmColumn;
    SqlName, TypeName: string;
  end;

  { What a query by example joins. Joined is decided before composing: with no join the statement names
    the columns alone, as it always did. }
  TOrmQuery = class
  public
    Joined: Boolean;
    { the class of the query (t0), then the linked objects it goes through, as in a written query }
    Tables: TList<THqlTable>;
    Aliases: Int;
    { the links declared with LeftJoin, lowercase, each with those before it ('author', 'author.country'): those of
      the example, and for the order also those of the DAO's own order }
    Kept, OrderKept: TList<String>;
    { the example that gives the order: the one asked for, or the DAO's own order }
    Order: TOrmExample;
    constructor Create;
    { 't0.' when the query joins, '' otherwise. }
    function MainPrefix: string;
    { What goes before a column of that table. }
    function PrefixOf(Table: THqlTable): string;
    function Keeps(const LinkPath: string; Use: TOrmUse): Boolean;
  end;

  THqlPiece = class;

  { A row of a query that selects values, or several objects, or both (select b.Title, count(*) …,
    select a, count(b) …): in the order they were selected, from 0. A value that is NULL reads
    as '', 0, false. An object read as a value is its key. }
  TOrmRow = class
  private
    FNames: TList<String>;
  public
    Cells: TList<TOrmCount>;
    constructor Create(Names: TList<String>);
    function Count: Int;
    { The position of the value named with "as" in the select; an error if there is none. }
    function IndexOf(const Name: string): Int;
    function IsNull(Index: Int): Boolean;
    { A number in digits, a date as 2026-12-26, true and false as 1 and 0. }
    function AsText(Index: Int): string;
    function AsInteger(Index: Int): Int64;
    function AsFloat(Index: Int): Float64;
    function AsBoolean(Index: Int): Boolean;
    function Value(Index: Int): TOrmValue;
    { An object selected (select a, count(b) …): managed by the session, the same one for the same row
      whoever reads it. Nil if there is none (a left join that found nothing). }
    function AsObject(Index: Int): TObject;
  end;

  { An object managed by the session: the row with that key, in that table. }
  TOrmTracked = class
  public
    Entity: TObject;
    Plan: TOrmPlan;
    { as the library keeps it: the digits of a number or the text itself }
    Key: string;
    { the value of each column of the plan when the object was last read or written, as text:
      what Flush compares }
    Snapshot: TList<String>;
    { the version of the row when the session last read or wrote it (classes with a version): what
      a write asks for, whatever the object says now }
    ReadVersion: Int64;
    { to be deleted from the database at the next Flush }
    Removed: Boolean;
    { no longer managed: its slot in the list stays, empty }
    Gone: Boolean;
    { the lists for which the session knows what is in the database (loaded with LoadChildren, or
      of an object created with Persist): by lowercase property name, the keys of the rows }
    Known: TOrderedDictionary<string, TList<String>>;
    { the links Need has loaded for this object, by lowercase property name: also the ones found
      empty, so that they are not read again }
    Needed: TList<String>;
    { the keys of the managed objects that came from the same search (its own too): Need loads a
      link for all of them with one read. Nil for an object that came alone (Find, Require,
      Persist). Keys and not the objects: a list of objects holding each other is never freed }
    Batch: TList<String>;
  end;

  { The objects managed during a unit of work (e.g. a web request, or one run of a job): there is
    only one per class and key. It is attached to the database session (TOrmDatabase.Attach), so
    the DAOs of one unit of work share it; it is not created by hand: the DAO methods use it. }
  TOrmIdentityMap = class
  private
    FByKey: TOrderedDictionary<string, TOrmTracked>;
    { the same ones, in the order in which they became managed }
    FAll: TList<TOrmTracked>;
    FCount: Int;
    FFormulaValues: TDictionary<string, TOrmBound>;
    { the objects ForgetTable let go, by class and key: one that is still in the list of a managed object is
      not written by the cascade, which would put back what the statement changed }
    FLoose: TOrderedDictionary<string, TOrmTracked>;
    function IsLoose(Plan: TOrmPlan; Entity: TObject; const Key: string): Boolean;
    function SameTable(Found: TOrmTracked; Plan: TOrmPlan): Boolean;
    { True if a link that Flush follows has something to write. }
    function LinksPending(Found: TOrmTracked): Boolean;
    function ChangedColumns(Found: TOrmTracked): TList<Int>;
    function CascadeLink(Db: TOrmDatabase; Found: TOrmTracked; Link: TOrmLink): Int;
    procedure RemoveChildren(Db: TOrmDatabase; Found: TOrmTracked);
    procedure WriteChanges(Db: TOrmDatabase; Found: TOrmTracked; Changed: TList<Int>);
    procedure RemoveVersioned(Db: TOrmDatabase; Found: TOrmTracked);
    function SyncThrough(Db: TOrmDatabase; Found: TOrmTracked; Link: TOrmLink): Int;
    function NameOf(const TypeName, Key: string): string;
    function IsNewWithTextKey(Db: TOrmDatabase; Related: TOrmPlan; const Key: string): Boolean;
  public
    constructor Create;
    { The values of the parameters of the formulas, for the whole unit of work. }
    procedure SetFormulaValue(const Name: string; Kind: TOrmKind; const Value: TOrmValue);
    function FormulaValue(const Name: string): TOrmBound;
    { Nil if that row is not managed. }
    function Find(const TypeName, Key: string): TOrmTracked;
    function Track(Plan: TOrmPlan; Entity: TObject; const Key: string): TOrmTracked;
    procedure Forget(const TypeName, Key: string);
    procedure Clear;
    { how many objects it manages }
    function Count: Int;
    { From now on "how it was" is how it is now. }
    procedure Remember(Found: TOrmTracked);
    { Brings to the database the linked objects of a managed object, for the links declared with
      cascade: the object of a Reference that has no row yet is inserted, and its key goes into the
      link; the items of a known list receive the key of the object, new ones are inserted,
      detached ones are rewritten, and with orphans the rows of the items removed from the list are
      deleted. Returns how many rows it wrote or deleted. }
    function Cascade(Db: TOrmDatabase; Found: TOrmTracked): Int;
    { The list PropertyName of Found is known: the database has the rows with those keys. }
    procedure KnowList(Found: TOrmTracked; const PropertyName: string; Keys: TList<String>);
    { Writes what has changed in the managed objects (only the changed columns), then deletes the
      rows of the objects to delete; OnlyDatabase restricts to one database, '' means all.
      Returns how many rows it wrote or deleted. A row that is gone: the host's "row not found" error. }
    function Flush(Db: TOrmDatabase; const OnlyDatabase: string): Int;
    procedure BeforeCommit(Db: TOrmDatabase; const Conn: string);
    procedure AfterRollback(const Conn: string);
    function Unwritten: string;
    { The first managed object of the table of this class that has something Flush would write ("TBook 7"),
      or ''. }
    function PendingOn(Plan: TOrmPlan): string;
    { The objects of the table of this class, whatever class reads it, are no longer managed: the rows have
      changed behind them. }
    procedure ForgetTable(Plan: TOrmPlan);
  end;

  TOrmDao = class
  private
    FPlan: TOrmPlan;
    FDatabase: TOrmDatabase;
    function Entities: TOrmIdentityMap;
    { True if Entity is the very object the session manages for its key. }
    function IsFollowed(Entity: TObject): Boolean;
    procedure NeedFollowed(Entity: TObject; const What: string);
    { The object the session manages for the row read into Row: the one that was already there, or
      Row itself, which is managed from here on. }
    function Adopt(Source: TOrmPlan; Row: TObject): TObject;
    procedure BindValue(const Param: string; Kind: TOrmKind; const Value: TOrmValue; const What: string);
    procedure ReadThrough(Related: TOrmPlan; RelatedClass: TOrmClass; Link: TOrmLink; Keys: TList<String>;
      Into: TList<TObject>; Owners: TList<String>);
    function ColumnFor(const PropertyName, What: string): TOrmColumn;
    { The query for an example and an order: its class, the links to keep, and whether it joins. }
    function QueryFor(Example: TOrmExample; const OtherProperty: string): TOrmQuery;
    { True if the name can join a table: it has a dot, or is a linked object. }
    function MayJoin(const PropertyName: string): Boolean;
    { Where PropertyName is: a property of the class, one reached through linked objects, whose tables the
      query then joins, or a linked object, by its key. }
    function TargetFor(Query: TOrmQuery; const PropertyName, What: string; Use: TOrmUse): TOrmTarget;
    function MainTarget(Query: TOrmQuery; Column: TOrmColumn): TOrmTarget;
    { The link called LinkName of a class a path goes through: an error if it cannot be crossed. }
    function LinkToCross(Source: TOrmPlan; const LinkName, What, Path: string): TOrmLink;
    { Adds to Into the links of Example.LeftJoin. }
    procedure AddKept(Example: TOrmExample; Into: TList<String>);
    { The joins of the order for a statement that has none (a count, a sum): the rows it loses are lost there too. }
    procedure JoinForOrder(Query: TOrmQuery; const FirstProperty: string);
    { The one value of «select Expression(column) as row_value» over the rows of the example. }
    function Aggregate(Example: TOrmExample; const PropertyName, Operation, What: string; Kind: TOrmKind; out Value: TOrmValue): Boolean;
    { The linked object of a fetched join, read from the current row: nil if the row has none. }
    function Fetched(Join: THqlTable; Followed: Boolean): TObject;
    { ' from table', with the joins of the query. }
    function FromOf(Query: TOrmQuery): string;
    function Condition(Target: TOrmTarget; Compare: TOrmCompare; Kind: TOrmKind; const Value: TOrmValue;
      IgnoreCase: Boolean; Bound: TList<TOrmBound>): string;
    function WhereOf(Query: TOrmQuery; Example: TOrmExample; Bound: TList<TOrmBound>): string;
    function OrderOf(Query: TOrmQuery; const FirstProperty: string; FirstDescending: Boolean): string;
    procedure Search(Example: TOrmExample; const FirstProperty: string; FirstDescending: Boolean; Offset, Limit: Int64;
      Into: TList<TObject>; Followed: Boolean);
    procedure Bind(const Param: string; Entity: TObject; Column: TOrmColumn);
    procedure Fill(Target: TObject);
    procedure FillWith(Source: TOrmPlan; Target: TObject);
    { What a written query asks of the DAO: the rows of a composed statement as managed objects
      (Limit -1: all of them), and the number a counting statement gives. }
    procedure ReadComposed(const Sql: string; Bound: TList<TOrmBound>; Fetches: TList<THqlTable>; MayMiss: Boolean;
      Offset, Limit: Int64; Into: TList<TObject>);
    { The object of a table of a written query, read from the current row, where its columns have that
      prefix, and managed from here on: nil if the row has none. }
    function ReadObject(Table: THqlTable; const Prefix: string): TObject;
    function CountComposed(const Sql: string; Bound: TList<TOrmBound>): Int64;
    { Runs a statement that changes the rows of the table of this class: how many. }
    function ExecuteComposed(const Sql: string; Bound: TList<TOrmBound>): Int;
    { The rows of a statement that selects values, each named col_0, col_1… }
    procedure ReadValues(const Sql: string; Bound: TList<TOrmBound>; Columns: TList<THqlPiece>; Names: TList<String>;
      Offset, Limit: Int64; Into: TList<TOrmRow>);
    function LinkFor(const PropertyName, What: string; IsList: Boolean): TOrmLink;
    procedure ReadRelated(Related: TOrmPlan; RelatedClass: TOrmClass; Match: TOrmColumn; Keys: TList<String>;
      const Order: string; Into: TList<TObject>);
    procedure NeedSameClass(Entity: TObject; const What: string);
    function KeyOf(Entity: TObject): string;
    { The key given to a method for number keys, or for text keys, as the library keeps it: the
      class must have a key of that kind. }
    function IntegerKey(KeyValue: Int64; const What: string): string;
    function TextKey(const KeyText, What: string): string;
    { The number of a key the library keeps; 0 for a text key. }
    function KeyNumber(const KeyValue: string): Int64;
    function GetKey(const KeyValue: string; Target: TObject): Boolean;
    function RowKeyThere(const KeyValue: string; Seen: Boolean): Boolean;
    function DeleteKey(const KeyValue: string): Boolean;
    function FindKey(const KeyValue: string): TObject;
    function RequireKey(const KeyValue: string): TObject;
  protected
    { A new object of the class of this DAO: Result := TCategory.Create(). }
    function NewEntity: TObject; virtual; abstract;
    { The database it works on: the one given to Create; a DAO that finds it elsewhere overrides this. }
    function Db: TOrmDatabase; virtual;
    { The name by which messages refer to this DAO: here the name of the class. }
    function Title: string; virtual;
    { The order of a query that does not ask for one: here the key; a DAO can give another
      (Into.OrderBy('Name')). }
    procedure DefaultOrder(Into: TOrmExample); virtual;
  public
    { Database may be nil for a DAO that overrides Db. }
    constructor Create(Database: TOrmDatabase);
    { The mapping of the class, read once per DAO. }
    function Plan: TOrmPlan;
    { Fills Target with the row with that key. False, and Target stays as it is, if there is none. }
    function Get(KeyValue: Int64; Target: TObject): Boolean;
    { Like Get, but the row must exist: otherwise the host's "row not found" error. }
    procedure Load(KeyValue: Int64; Target: TObject);
    function Exists(KeyValue: Int64): Boolean;
    function RowThere(KeyValue: Int64; Seen: Boolean): Boolean;
    { All the rows, in key order, added to Into. }
    procedure FindAll(Into: TList<TObject>);
    function Count: Int64;
    { A new row. With a zero key the database chooses it, and the object receives it; returns
      the key. A key or a unique value already present: the host's error. }
    function Save(Entity: TObject): Int64;
    { Writes all the columns of the row with the key of the object. False if the row does not exist. }
    function Update(Entity: TObject): Boolean;
    { Save if the key is zero or the row does not exist, otherwise Update. }
    procedure SaveOrUpdate(Entity: TObject);
    { False if the row did not exist. }
    function Delete(KeyValue: Int64): Boolean;
    { ---- a class whose key is a text ----
      The key is given by the program (the code of a country), never chosen by the database: Save
      and Persist refuse an empty one, and return 0. The methods above are for number keys, these
      for text keys: each refuses a class of the other kind. Everything else (searches, managed
      objects, Flush, written queries) is the same for the two. }
    function GetByText(const KeyText: string; Target: TObject): Boolean;
    procedure LoadByText(const KeyText: string; Target: TObject);
    function ExistsByText(const KeyText: string): Boolean;
    function DeleteByText(const KeyText: string): Boolean;
    { ---- associations: loaded only when asked for here ---- }
    { The linked object (Mapping.Reference) into the property of Entity. False, and the property
      stays as it is, if the link is zero or the row does not exist. }
    function LoadReference(Entity: TObject; const PropertyName: string): Boolean;
    { Lazy loading, in the form a language without proxies allows: the link of a managed object
      (an object or a list, many to many too) is loaded when the program says it needs it, and
      only if it is not there yet. If the object came from a search (Query, QuerySome), the link
      is loaded with the same read for all the objects of that search that do not have it: asking
      inside a loop costs one read, not one per object (Hibernate's batch fetching). The session
      remembers: a link found empty is not read again. Returns for how many objects it was
      loaded; 0 if it was already there. }
    function Need(Entity: TObject; const PropertyName: string): Int;
    { ---- the query language ---- }
    { A query written as text, about classes and properties (pasbernate.hql), in the manner of
      Hibernate's createQuery:

        Books.CreateQuery('from TBook b where b.Author.Name = :name and b.Pages > 100 order by b.Title')
          .SetText('name', 'Calvino').List(Found);

      The class after "from" is the one of this DAO. A text that does not hold, or a name the
      classes do not have, is an EOrmMapping raised here, with the column. The objects it gives
      are managed by the session, like those of Query. }
    function CreateQuery(const Text: string): TOrmHql;
    { The same for a text already read (HqlParse): the tree is only read, never written, so one
      tree serves any number of queries. }
    function CreateQueryFor(Statement: THqlStatement): TOrmHql;
    { A query the class declares with a name (Mapping.NamedQuery): read once, with the mapping. }
    function NamedQuery(const Name: string): TOrmHql;
    { The value of a parameter of the formulas (Mapping.Formula: ":today"), given once: it holds
      for every DAO and every query of the same unit of work, until it is given again. A read
      that meets a formula whose parameter has no value is an error. }
    procedure FormulaParam(const Name: string; Kind: TOrmKind; const Value: TOrmValue);
    procedure FormulaInteger(const Name: string; Value: Int64);
    procedure FormulaText(const Name, Value: string);
    procedure FormulaDate(const Name: string; const Value: TDate);
    { The same for all the objects of a list, with a single read (not one per object).
      Each object receives its own copy, even when the linked object is the same. }
    procedure LoadReferences(Entities: TList<TObject>; const PropertyName: string);
    { The linked objects (Mapping.Children) into the list of Entity, which must be empty;
      returns how many. }
    function LoadChildren(Entity: TObject; const PropertyName: string): Int;
    procedure LoadChildrenOf(Entities: TList<TObject>; const PropertyName: string);
    { ---- by example ---- }
    { The rows that resemble the example, in its order, added to Into. Example nil: all of them. }
    procedure FindFiltered(Example: TOrmExample; Into: TList<TObject>);
    { The same, skipping Offset of them and taking at most Limit. }
    procedure FindSome(Example: TOrmExample; Offset, Limit: Int64; Into: TList<TObject>);
    { The first one, into Target. False, and Target stays as it is, if there is none. }
    function FindFirst(Example: TOrmExample; Target: TObject): Boolean;
    { How many rows FindFiltered gives: also those an order through a link loses are not counted. }
    function CountFiltered(Example: TOrmExample): Int64;
    { The same for FindSorted, with its FirstProperty: the total of a paged table. }
    function CountSorted(Example: TOrmExample; const FirstProperty: string): Int64;
    { Projections: what the rows of an example (those FindFiltered gives) add up to, without reading them.
      CountBy: how many rows for each value of a property (or of 'Link.Property'), the rows
      without a value first, then in the order of the value; by a linked object ('Author'), for each key.
      With 'Link.Property' the rows with no linked object are not counted, unless LeftJoin keeps them.
      SumOf: the sum of an integer property; SumFloatOf: of a number, integer or not. Zero when
      no row is found. }
    procedure CountBy(Example: TOrmExample; const PropertyName: string; Into: TList<TOrmCount>);
    function SumOf(Example: TOrmExample; const PropertyName: string): Int64;
    function SumFloatOf(Example: TOrmExample; const PropertyName: string): Float64;
    { Like FindSome, but before any other order comes the property FirstProperty ('' if none):
      it is the order chosen by whoever is looking at a paged table. }
    procedure FindSorted(Example: TOrmExample; const FirstProperty: string; FirstDescending: Boolean; Offset, Limit: Int64;
      Into: TList<TObject>);
    { ---- objects managed by the session: the same row is the same object ---- }
    { The object of the row with that key: the same one at every call in the unit of work, from
      any DAO. Nil if the row does not exist (in Blaise using a nil crashes the program: check it,
      or call Require). }
    function Find(KeyValue: Int64): TObject;
    { Like Find, but the row must exist: otherwise the host's "row not found" error. }
    function Require(KeyValue: Int64): TObject;
    { The same two for a class whose key is a text. }
    function FindByText(const KeyText: string): TObject;
    function RequireByText(const KeyText: string): TObject;
    { Like FindFiltered, FindSome and FindFirst, but the objects are managed: a row the session
      already manages comes back with its object, as it is now, not read again. QueryFirst gives nil
      if there is none. }
    procedure Query(Example: TOrmExample; Into: TList<TObject>);
    procedure QuerySome(Example: TOrmExample; Offset, Limit: Int64; Into: TList<TObject>);
    function QueryFirst(Example: TOrmExample): TObject;
    { Reads a managed object again from the database, column by column (a NULL column brings it back
      to the value of a new object). False if the row is gone: the object stays as it is and is no
      longer managed. Useful after a hand-written statement, which the session does not see. }
    function Refresh(Entity: TObject): Boolean;
    { From here on the session no longer manages it: another Find reads the row into a new object. }
    procedure Evict(Entity: TObject);
    function Contains(Entity: TObject): Boolean;
    { The session forgets all the objects, of every class. }
    procedure Clear;
    { ---- writing what changes ---- }
    { A new row, at once (like Save: the object receives the key), and from here on the object is managed. }
    function Persist(Entity: TObject): Int64;
    { A managed object to delete from the database: the row is deleted at the next Flush; right
      away Find no longer gives it and Contains says no. }
    procedure Remove(Entity: TObject);
    { Writes what has changed in all the managed objects, of every class: one update per
      object, with only the changed columns. Returns how many rows it wrote or deleted. }
    function Flush: Int;
  end;

  { A DAO for a described class, without writing a class for it:
    Authors := TOrmEntityDao.CreateFor(Database, 'TAuthor'). }
  TOrmEntityDao = class(TOrmDao)
  private
    FTypeName: string;
  protected
    function NewEntity: TObject; override;
  public
    constructor CreateFor(Database: TOrmDatabase; const TypeName: string);
  end;

  { The session, as in Hibernate: the one door of a unit of work, for every class.
      Session := TOrmSession.Create(Database);
      Session.CreateQuery('from TBook b where b.Author.Name = :name').SetText('name', 'Calvino').List(Found);
      Book := TBook(Session.Get('TBook', 7));
      Session.Persist(Another);  Session.Remove(Book);  Session.Flush();
    The class of a query is the one after "from"; that of an object is its own. Behind there is a
    DAO per class (DaoOf), made the first time it is needed, and the identity map of the database
    session: an object read here is the same object a DAO of that class gives, and the other way
    round. A session is light: it holds no rows, the identity map does. }
  TOrmSession = class
  private
    FDatabase: TOrmDatabase;
    FDaos: TOrderedDictionary<string, TOrmDao>;
    function DaoOfEntity(Entity: TObject; const What: string): TOrmDao;
  public
    constructor Create(Database: TOrmDatabase);
    { The DAO of a class, by the name of the class (case-insensitive): for what the session
      does not offer itself (by example, CountBy…). An error if nobody describes the class. }
    function DaoOf(const TypeName: string): TOrmDao;
    { A written query on any class: Hibernate's session.createQuery. }
    function CreateQuery(const Text: string): TOrmHql;
    { A query the class declares with a name (Mapping.NamedQuery). }
    function NamedQuery(const TypeName, Name: string): TOrmHql;
    { The value of a parameter of the formulas, for the whole unit of work (see TOrmDao). }
    procedure FormulaParam(const Name: string; Kind: TOrmKind; const Value: TOrmValue);
    procedure FormulaInteger(const Name: string; Value: Int64);
    procedure FormulaText(const Name, Value: string);
    procedure FormulaDate(const Name: string; const Value: TDate);
    { The object of that row, the same at every call; nil if the row is not there (Hibernate's get). }
    function Get(const TypeName: string; Key: Int64): TObject;
    { Like Get, but the row must be there: the host's "row not found" error otherwise. }
    function Require(const TypeName: string; Key: Int64): TObject;
    { The same two for a class whose key is a text. }
    function GetByText(const TypeName, KeyText: string): TObject;
    function RequireByText(const TypeName, KeyText: string): TObject;
    { A new object becomes a row and is managed from here on; gives the key. }
    function Persist(Entity: TObject): Int64;
    { The row of a managed object is deleted at the next Flush (or at the commit). }
    procedure Remove(Entity: TObject);
    function Refresh(Entity: TObject): Boolean;
    procedure Evict(Entity: TObject);
    function Contains(Entity: TObject): Boolean;
    { A link of a managed object, loaded when needed (TOrmDao.Need). }
    function Need(Entity: TObject; const PropertyName: string): Int;
    { Writes what changed in the managed objects, on every database: how many rows. }
    function Flush: Int;
    { Forgets every managed object. }
    procedure Clear;
    { How many objects are managed; what Flush would write, as a text ('' if nothing). }
    function Count: Int;
    function Unwritten: string;
  end;

  { A table of a query: the one of the class, or one reached through a link. }
  THqlTable = class
  public
    { Alias: the one of the SQL (t0, t1); Name: the one of the query, lowercase ('' if none);
      Path: what a path with dots looks for (the alias of the owner, a dot, the link) }
    Alias, Name, Path: string;
    Plan: TOrmPlan;
    RelatedClass: TOrmClass;
    Parent: THqlTable;
    Link: TOrmLink;
    { ' join table t1 on …' ('' for the class of the query) }
    JoinSql: string;
    { joined with a left join of its own, written in the query or not }
    IsLeft: Boolean;
    { its columns are read too, each as alias_column, into an object given to its owner }
    Fetched: Boolean;
    { written in the query (the class after "from", a join), not reached by a path with dots: a property
      with no alias is looked for here }
    Declared: Boolean;
    { a class of its own, not reached through a link; and written after a comma }
    Independent, IsRoot: Boolean;
    { a row can have nothing here: a left join, or something before a right join }
    MayMiss: Boolean;
    { a row of the class of the query can go with several of these: the items of a list, a class of its own,
      whatever is linked to them }
    Many: Boolean;
    { the rows are grouped by this object: all its columns are in the "group by" }
    Grouped: Boolean;
  end;

  { A translated piece of a written query. A plain column carries its Column; a literal or a
    parameter is a value still to bind (IsValue): how it is bound depends on what it meets. }
  THqlPiece = class
  public
    Sql: string;
    Kind: TOrmKind;
    Column: TOrmColumn;
    IsValue: Boolean;
    Value: TOrmValue;
    { a value that is NULL (SetNull): it goes with any type }
    IsNull: Boolean;
    Position: Int;
    { for an object compared by its key (b.Author = a): its class and its table }
    EntityName, EntityTable: string;
    { for what several pieces have in common: none of them is a column or an expression }
    OnlyValues: Boolean;
    { an object that is selected: its table, and the name its key has among what is selected }
    ObjectTable: THqlTable;
    KeyName: string;
    { neither a value nor a plain column: what the database gives for a Float64 can be a whole number }
    function IsComposed: Boolean;
  end;

  { Where a query between parentheses is: after "exists"; as one value, or one row; after "in", "all" and
    "any"; or with names for its columns, for a query that goes around it. }
  THqlPlace = (hlExists, hlValue, hlRows, hlNamed);

  { What is read of a query inside another: nothing but whether there are rows, values (an object is its
    key), or values and whole objects. }
  THqlReading = (hrExists, hrKeys, hrWhole);

  { A query written as text, ready to receive its parameters and to be run: it comes from
    TOrmDao.CreateQuery. The Set… methods return the query itself, so that they can be chained;
    a name the query does not have is an error.

    What the language has: "[select [distinct] alias] from Class [as] [alias]", joins
    ("[inner | left | right] join [fetch] alias.Link [[as] alias] [with | on condition]": a linked object or
    a list, many to many too; "join Class alias on condition": a class with no link), several classes
    ("from A a, B b", "cross join"), "select" of any object (a.Link, several of them, with values beside), "is [not] empty" and size() on a list, "select" of values with
    count, sum, min, max, avg, "group by" and "having" (read with Rows), "where" with = <> != < <= > >=,
    [not] like and ilike with "escape", [not] in (…) and in :list, [not] between … and …, is [not] null,
    a Boolean alone, is [not] true and false, and, or, not, parentheses, + - * / %, ||,
    "case" in its two forms, the functions listed in pasbernate.functions; "order by" with asc, desc, nulls first and nulls
    last, or the position of what is selected; "limit" and "offset"; comments; a query between
    parentheses in a condition ("x in (select …)", "exists (…)", "x = (select max(…) …)"), which can
    name the aliases of the query around it, start from one of its links ("from a.Books b") and have its own
    order and limit; "is [not] distinct from"; "(a, b) = (c, d)", "(a, b) in (…)"; queries put together with
    "union", "union all", "intersect", "except". A path with
    dots goes through linked objects (b.Author.Name): as in HQL the linked table is joined with an inner
    join, so a row with no linked object is not among the results, wherever the path is written ("left join
    b.Author a" and a.Name keep it); "id" is the key whatever its name, and b.Author.id needs no join. Numbers, texts between quotes, true and false can be written in
    the text: like the parameters, they never reach the SQL, they are bound.

    And "update [versioned] Class [as] [alias] set property = value, … [where …]" and "delete [from] Class
    [as] [alias] [where …]", run with Execute: there a path with dots is a subquery, not a join,
    and the rows with no linked object are left alone. }
  TOrmHql = class
  private
    FDao: TOrmDao;
    FPlan: TOrmPlan;
    FTitle: string;
    FStatement: THqlStatement;
    FDialect: TOrmDialect;
    FValues: TList<TOrmBound>;
    { given by SetFirst and SetMax; -1: not given, what the text says counts }
    FFirst, FMax: Int64;
    { while translating }
    FTables: TList<THqlTable>;
    { inside a subquery: the tables of the queries around it, the nearest last (their aliases can be
      named); and how many SQL aliases have been given, so that each table has its own }
    FOuter: TList<TList<THqlTable>>;
    FAliases: Int;
    { the last list ItemsWith looked into: the class of its items }
    FItemPlan: TOrmPlan;
    { how many «not» are around the condition being written: there an unknown result must stay unknown }
    FNotDepth: Int;
    FEntityAsKey: Boolean;
    FBound: TList<TOrmBound>;
    FChecking: Boolean;
    { translating the fixed filter of a class: values are written in the text, parameters are those of the formulas }
    FFilter: Boolean;
    FNoAggregates: Boolean;
    { translating an "update" or a "delete": the one table it can name is t0 (see EnterLink) }
    FChanging: Boolean;
    { there: the linked objects the paths go through, and the condition that each of them exists }
    FNeededPaths, FNeeded: TList<String>;
    { the same value, written twice in a query that groups, is one parameter (see Translated); each of the
      queries put together by a "union" has its own }
    FShare: Boolean;
    FShareScope: Int;
    { MySQL and MariaDB: what the rows are grouped by, when there are values in it; and whether it is being
      looked for (not inside a count or a sum, nor inside itself) }
    FGroupPrints: TList<String>;
    FMatchGroups: Boolean;
    { the moment of "local date" and the like: one for the whole query }
    FHasNow: Boolean;
    FNow: TInstant;
    { the lists asked with "join fetch", and the conditions of those asked without "left" }
    FListFetches: TList<String>;
    FFetchConditions: string;
    { the fixed filters that belong in the "where": that of the class of the query, until a right join
      takes it into its own condition }
    FMainFilters: TList<String>;
    { The class of this list a property with no alias belongs to; nil if none has it. }
    function Exposing(Tables: TList<THqlTable>; Node: THqlNode): THqlTable;
    { The table of a class named in the query beside its own. }
    function ClassTable(const Name: string; At: Int): THqlTable;
    { True if what is joined is a class and not a link. }
    function NamesClass(Join: THqlJoin): Boolean;
    procedure AddJoin(Table: THqlTable; Join: THqlJoin; const Middle, MiddleOn, Linked: string);
    { Where a path that is an object leads (a, b.Author, b.Author.Country), joined if it was not; nil if it
      is not an object of this query. KeepRows: the rows with no such object stay (what the path goes through
      before it has to be there all the same). }
    function ObjectOf(Node: THqlNode; KeepRows: Boolean): THqlTable;
    { The joins of a path that is looked at and not written. }
    procedure OnlyJoin(Node: THqlNode);
    function ObjectPiece(Table: THqlTable; At: Int): THqlPiece;
    { What the rows are ordered by: a value, or an object, by its key. }
    function SortedOf(Node: THqlNode): THqlPiece;
    { What comes after "group by"; an object is all its columns. }
    function GroupingOf(Groups: TList<THqlNode>): string;
    { The column of a link, which is the key of the linked object. }
    function LinkKeySql(Owner: THqlTable; Link: TOrmLink; Related: TOrmPlan): string;
    { True if the last translation selected one object and nothing else. }
    function GivesOneObject: Boolean;
    procedure ReadLists(Found: TList<TObject>);
    { what a query of values selects, and the names given with "as" }
    FColumns: TList<THqlPiece>;
    FNames: TList<String>;
    { True if the query gives objects of its own class: no select, or "select alias". }
    function IsEntityQuery: Boolean;
    function Stop(const Fault: string; At: Int; const First, Second: string): EOrmMapping;
    function KindWord(Kind: TOrmKind): string;
    function Given(const Name: string): TOrmBound;
    function Put(const Name: string; Kind: TOrmKind; const Value: TOrmValue): TOrmHql;
    { Where a link of a path with dots leads, joined if it was not: with an inner join, as in HQL, or, with
      KeepRows, with one that loses no row of the owner. }
    function TableFor(Parent: THqlTable; Link: TOrmLink; KeepRows: Boolean): THqlTable;
    { The table a path starts from, and the index of the first name to resolve in it. }
    function StartOf(Node: THqlNode; out Index: Int): THqlTable;
    { A path that ends at a link (an object or a list): its owner and the link. }
    procedure LinkAt(Node: THqlNode; KeepSteps, KeepOwner: Boolean; out Owner: THqlTable; out Link: TOrmLink);
    { '(select What from the items of the list of this owner)'. }
    function ItemsOf(Node: THqlNode; const What: string): string;
    function ItemsWith(Node: THqlNode; const What: string; Member: THqlPiece): string;
    function OperandOf(Node: THqlNode): THqlPiece;
    procedure JoinOf(Join: THqlJoin);
    function Fetches: TList<THqlTable>;
    function PathOf(Node: THqlNode): THqlPiece;
    function ValueOf(Node: THqlNode): THqlPiece;
    function PlainValueOf(Node: THqlNode): THqlPiece;
    { Like ValueOf, where "null" can be written: what a "case" gives. }
    function BranchOf(Node: THqlNode): THqlPiece;
    function CaseOf(Node: THqlNode): THqlPiece;
    { A function: the line of pasbernate.functions that fits, and its SQL. }
    function FunctionOf(Node: THqlNode): THqlPiece;
    function FunctionSql(Line: TOrmFunction; Node: THqlNode; Pieces: TList<THqlPiece>; Common: THqlPiece): string;
    function ArgumentOf(const Letter: string; Node: THqlNode; Piece, Common: THqlPiece): string;
    { The type several pieces have together, as a piece to write the values against. }
    function CommonOf(Pieces: TList<THqlPiece>): THqlPiece;
    { One of those pieces, written as what they have in common. }
    function WrittenAs(Piece, Common: THqlPiece): string;
    { "local date", "current_timestamp"…: nil if it is none of them. }
    function NowOf(const Name: string; At: Int): THqlPiece;
    { A text in which two expressions that are the same are the same. }
    function PrintOf(Node: THqlNode): string;
    { True if an expression has something to bind in it. }
    function HasValues(Node: THqlNode): Boolean;
    function BoundAs(Kind: TOrmKind; const Value: TOrmValue; const Name: string): string;
    procedure KeepGroups(Groups: TList<THqlNode>);
    { The SQL of a piece: a value is bound here, as Against wants it (nil: as it is). }
    function Written(Piece, Against: THqlPiece): string;
    procedure NeedTogether(Left, Right: THqlPiece);
    function IsNumber(Piece: THqlPiece): Boolean;
    function ConditionOf(Node: THqlNode): string;
    { A Boolean as a condition: "value = true". }
    function TruthOf(Node: THqlNode): string;
    { "is [not] true", "is [not] false": never unknown. }
    function IsTrueOf(Node: THqlNode): string;
    function InListOf(Node: THqlNode): string;
    function EscapeOf(Node: THqlNode; IgnoreCase: Boolean): string;
    { What is not known before the query is run: a parameter while only names and types are checked. }
    function IsOpen(Piece: THqlPiece): Boolean;
    { One item of "order by", with its direction and the place of the rows with no value. Again: the
      same value written a second time, for a database that has no "nulls first". }
    function OrderedBy(Order: THqlOrder; const Sql, Again: string): string;
    { How many rows to skip and to take: SetFirst and SetMax, or what the text says; -1 no limit. }
    function RowNumberOf(Node: THqlNode; Asked: Int64; const Clause: string): Int64;
    procedure RowsWanted(out Offset, Limit: Int64);
    function NewAlias: string;
    { A query between parentheses, which selects Count values; what they are goes into Columns. }
    function SubqueryOf(Sub: THqlStatement; At: Int; Place: THqlPlace; Count: Int; Columns: TList<THqlPiece>): string;
    function SubqueryPiece(Node: THqlNode; Place: THqlPlace): THqlPiece;
    { A query, with no parentheses. Named: its columns are col_0, col_1…; Wanted: what each has in common with
      those of the other queries of a "union" (nil: it is alone). }
    function SelectOf(Sub: THqlStatement; Asked: THqlReading; Named: Boolean; Wanted, Columns: TList<THqlPiece>): string;
    { The same for queries put together ("union" and its like). }
    function SetOf(Sub: THqlStatement; Asked: THqlReading; Wanted, Columns: TList<THqlPiece>): string;
    function SetCommon(Found: TList<TList<THqlPiece>>; Members: TList<THqlStatement>): TList<THqlPiece>;
    function SetOrderName(Sub: THqlStatement; Node: THqlNode; Columns: TList<THqlPiece>): string;
    function SetOrder(Sub: THqlStatement; Columns: TList<THqlPiece>; out Around: Boolean): string;
    function SetTranslated(Counting: Boolean): string;
    { A value or a column as one of the columns of a "union". }
    function AsWanted(Piece, Common: THqlPiece): string;
    function OrderInside(Sub: THqlStatement; Columns: TList<THqlPiece>; Named: Boolean): string;
    function LimitInside(Sub: THqlStatement): string;
    { What is selected that an item of "order by" names (by its name, its position, the same expression): -1 if
      it is something else. }
    function SelectedAt(Sub: THqlStatement; Sorted: THqlNode; Columns: TList<THqlPiece>): Int;
    { What is grouped by, a position replaced by what is selected there. }
    function GroupsOf(Sub: THqlStatement): TList<THqlNode>;
    { "from a.Books b": the class of Main, and how its rows go with those of the query around. }
    procedure LinkedRoot(Path: THqlNode; Main: THqlTable; out Middle, Condition: string);
    { A query inside one more, which gives the same rows. }
    function Derived(const Sql: string): string;
    { Several values between parentheses, compared together. }
    function TupleCondition(Node: THqlNode): string;
    function TupleIn(Node: THqlNode): string;
    function TupleRows(Tuple: THqlNode; Sub: THqlStatement; const Word: string; Place: THqlPlace): string;
    function StartMain: THqlTable;
    function Translated(Counting: Boolean): string;
    function EnterLink(Node: THqlNode; Index: Int; Link: TOrmLink): THqlNode;
    function LeaveLink(Link: TOrmLink; const What: string; Needed: Boolean): string;
    { True in an "update" or a "delete", outside its subqueries. }
    function AtTopOfChange: Boolean;
    function AssignedColumn(Path: THqlNode; out Target: THqlPiece): TOrmColumn;
    function AssignedValue(Node: THqlNode; Target: THqlPiece; out Direct: Boolean): string;
    function ChangeSql: string;
    procedure NeedReading;
    { "select distinct a … order by": what orders the objects must be one for each of them. }
    procedure NeedOneForEach(Node: THqlNode; const Sql: string);
  public
    constructor Create(Dao: TOrmDao; Statement: THqlStatement; Dialect: TOrmDialect);
    { A query that can only be checked (Check): there is no DAO, hence no database. }
    constructor CreateToCheck(Plan: TOrmPlan; Statement: THqlStatement);
    (* The condition of the statement as the fixed filter of its class: SQL with the columns
       written {alias}.column and the parameters as those of the formulas. Only the properties of
       the class itself; a value is a whole number, true or false. *)
    function FilterSql: string;
    function SetText(const Name, Value: string): TOrmHql;
    function SetInteger(const Name: string; Value: Int64): TOrmHql;
    function SetFloat(const Name: string; Value: Float64): TOrmHql;
    function SetBoolean(const Name: string; Value: Boolean): TOrmHql;
    function SetDate(const Name: string; const Value: TDate): TOrmHql;
    function SetTime(const Name: string; const Value: TTime): TOrmHql;
    function SetDateTime(const Name: string; const Value: TDateTime): TOrmHql;
    function SetInstant(const Name: string; const Value: TInstant): TOrmHql;
    { NULL, whatever the type: no comparison with it is true, ":name is null" is. }
    function SetNull(const Name: string): TOrmHql;
    { A list of values, for "in :name" and "in (:name)" only (Hibernate's setParameterList). The values
      are copied. An empty list: "in" is false for every row, "not in" is true. }
    function SetIntegers(const Name: string; Values: TList<Int>): TOrmHql;
    function SetTexts(const Name: string; Values: TList<String>): TOrmHql;
    { Paging, as Hibernate's setFirstResult and setMaxResults: how many rows to skip, how many to take.
      Each one takes the place of the "offset" or the "limit" written in the text. }
    function SetFirst(Offset: Int64): TOrmHql;
    function SetMax(Limit: Int64): TOrmHql;
    { Names, types and literals are checked without running anything: the parameters need no
      value yet. CreateQuery does it. }
    procedure Check;
    { The objects found, managed by the session, added to Into. They are of the class of the query, or
      of another one when a single object is selected ("select b.Author from TBook b"): one for each row,
      nil where there is none. }
    procedure List(Into: TList<TObject>);
    { The first one, or nil. }
    function First: TObject;
    { How many objects List would give, or how many rows Rows would, when there are objects in them
      (order and paging do not count). }
    function Count: Int64;
    { For a query that selects values ("select b.Title, b.Pages * 2 as double …", "select
      a.Name, count(b) … group by a.Name"), or objects other than its own ("select a, count(b) …
      group by a", "select b, b.Author …"): its rows, added to Into; or the first one (nil if none). }
    procedure Rows(Into: TList<TOrmRow>);
    function FirstRow: TOrmRow;
    { Runs an "update" or a "delete" (Hibernate's executeUpdate): how many rows it changed, as the database
      counts them (MySQL and MariaDB leave out of an "update" the rows that already had those values).
      In a transaction what is not written yet is written before, as for a query. The objects of that
      table the session manages are then forgotten (Evict): whoever reads those rows again has them as
      they are now. Objects with changes not written yet, outside a transaction, are an error and not
      a loss. Nothing cascades: no linked row and no row in the middle of a many-to-many link is touched. }
    function Execute: Int;
  end;

{ The entity session of a database session: created the first time it is asked for. }
function OrmIdentityMapOf(Db: TOrmDatabase): TOrmIdentityMap;

{ The associations of a plan checked all the way: the linked class exists, has a table, and the
  link is one of its integer columns. An error: EOrmMapping. (OrmPlanOf does not do it, because
  two classes can name each other.) }
procedure OrmCheckLinks(Found: TOrmPlan);
{ The mapping of Entity (its Mapping method, then what the host declared), checked. Nil if the
  class does not declare a table: it is not an entity. An error in the mapping: EOrmMapping. }
function OrmPlanOf(Entity: TObject): TOrmPlan;
{ The plan of the class a link leads to (and the class): an error if it is not described or mapped. }
function RelatedPlan(Found: TOrmPlan; Link: TOrmLink; out RelatedClass: TOrmClass): TOrmPlan;

implementation

procedure BindKind(Db: TOrmDatabase; const Param: string; Kind: TOrmKind; const Value: TOrmValue; const What: string); forward;

function IsNameByte(Value: Byte): Boolean;
begin
  Result := ((Value >= 48) and (Value <= 57)) or ((Value >= 65) and (Value <= 90)) or ((Value >= 97) and (Value <= 122)) or (Value = 95);
end;

{ The text of a formula as it is kept: every parameter (:today) takes a name of its own
  (:formula_today), so that it cannot be mistaken for those of the statement around it. A cast
  written with two colons (x::date) is left alone. }
function FormulaSql(const Text: string): string;
var
  Index: Int;
begin
  Result := '';
  Index := 0;
  while Index < Length(Text) do
  begin
    Result := Result + Copy(Text, Index, 1);
    if (Text[Index] = 58) and (Index + 1 < Length(Text)) and IsNameByte(Text[Index + 1]) and ((Index = 0) or (Text[Index - 1] <> 58)) then
      Result := Result + 'formula_';
    Index := Index + 1;
  end;
end;

function Replaced(const Text, What, With_: string): string;
var
  Rest: string;
  Position: Int;
begin
  Result := '';
  Rest := Text;
  Position := Pos(What, Rest);
  while Position >= 0 do
  begin
    Result := Result + Copy(Rest, 0, Position) + With_;
    Rest := Copy(Rest, Position + Length(What), Length(Rest) - Position - Length(What));
    Position := Pos(What, Rest);
  end;
  Result := Result + Rest;
end;

function OrmColumnSql(Column: TOrmColumn; const Prefix: string): string;
begin
  if Column.Formula = '' then
    Result := Prefix + Column.Column
  else
    Result := '(' + Replaced(Column.Formula, '{alias}.', Prefix) + ')';
end;

{ The fixed filter of the class for a table under that prefix: '' if the class has none. }
function OrmFilterSql(Plan: TOrmPlan; const Prefix: string): string;
begin
  Result := '';
  if Plan.Where <> '' then
    Result := '(' + Replaced(Plan.Where, '{alias}.', Prefix) + ')';
end;

function OrmAndFilter(Plan: TOrmPlan; const Prefix: string): string;
begin
  Result := '';
  if Plan.Where <> '' then
    Result := ' and ' + OrmFilterSql(Plan, Prefix);
end;

function OrmSelectList(Plan: TOrmPlan; const Prefix, NamePrefix: string): string;
var
  Index: Int;
  Column: TOrmColumn;
begin
  Result := '';
  for Index := 0 to Plan.Columns.Count - 1 do
  begin
    Column := Plan.Columns[Index];
    if Index > 0 then
      Result := Result + ', ';
    Result := Result + OrmColumnSql(Column, Prefix);
    if (Column.Formula <> '') or (NamePrefix <> '') then
      Result := Result + ' as ' + NamePrefix + Column.Column;
  end;
end;

{ Every statement of the ORM is prepared here: the parameters of the formulas in it take the
  values the unit of work was given. A parameter that is there more than once is still one: where a
  formula is both selected and grouped by, the database must see the same expression. }
procedure PrepareSql(Db: TOrmDatabase; const Database, Sql: string);
var
  Position, Finish, Index: Int;
  Whole, Rest, Name: string;
  Names: TList<String>;
  Given: TOrmBound;
begin
  if Pos(':formula_', Sql) < 0 then
  begin
    Db.Prepare(Database, Sql);
    Exit;
  end;
  Names := TList<String>.Create();
  Whole := '';
  Rest := Sql;
  Position := Pos(':formula_', Rest);
  while Position >= 0 do
  begin
    Finish := Position + 9;
    while (Finish < Length(Rest)) and IsNameByte(Rest[Finish]) do
      Finish := Finish + 1;
    Name := LowerCase(Copy(Rest, Position + 9, Finish - Position - 9));
    if Names.IndexOf(Name) < 0 then
      Names.Add(Name);
    Whole := Whole + Copy(Rest, 0, Position) + ':formula_' + IntToStr(Names.IndexOf(Name));
    Rest := Copy(Rest, Finish, Length(Rest) - Finish);
    Position := Pos(':formula_', Rest);
  end;
  Whole := Whole + Rest;
  { said before asking the database: the name the developer wrote, not the one of the statement }
  for Index := 0 to Names.Count - 1 do
    if OrmIdentityMapOf(Db).FormulaValue(Names[Index]) = nil then
      raise OrmFault('formula-param', [Names[Index]]);
  Db.Prepare(Database, Whole);
  for Index := 0 to Names.Count - 1 do
  begin
    Given := OrmIdentityMapOf(Db).FormulaValue(Names[Index]);
    BindKind(Db, 'formula_' + IntToStr(Index), Given.Kind, Given.Value, 'formula ' + Names[Index]);
  end;
end;

function TOrmPlan.ColumnList: string;
var
  Index: Int;
begin
  Result := '';
  for Index := 0 to Columns.Count - 1 do
  begin
    if Index > 0 then
      Result := Result + ', ';
    Result := Result + Columns[Index].Column;
  end;
end;

function TOrmPlan.ColumnOf(const PropertyName: string): TOrmColumn;
var
  Index: Int;
begin
  Result := nil;
  for Index := 0 to Columns.Count - 1 do
    if Columns[Index].Prop.LowerName = LowerCase(PropertyName) then
      Result := Columns[Index];
end;

function TOrmPlan.LinkOf(const PropertyName: string): TOrmLink;
var
  Index: Int;
begin
  Result := nil;
  for Index := 0 to Links.Count - 1 do
    if Links[Index].Nested.LowerName = LowerCase(PropertyName) then
      Result := Links[Index];
end;

function BuiltPlan(Entity: TObject): TOrmPlan; forward;

{ The plan of the class linked by Link. }
function RelatedPlan(Found: TOrmPlan; Link: TOrmLink; out RelatedClass: TOrmClass): TOrmPlan;
begin
  RelatedClass := OrmClassNamed(Link.Nested.TypeName);
  if RelatedClass = nil then
    raise OrmFault('related-not-described', [Found.TypeName, Link.Nested.Name, Link.Nested.TypeName]);
  Result := OrmPlanOf(RelatedClass.NewObject());
  if Result = nil then
    raise OrmFault('related-no-table', [Found.TypeName, Link.Nested.Name, Link.Nested.TypeName]);
end;

(* The plans already built, by class name in lower case: a plan does not change once it is built,
   and building one costs as much as a small query (and more with a filter, which is translated).
   Shared by every thread, hence the lock; it is not held while a plan is built, because a plan
   can ask for another (a filter, a link). They are thrown away when the declared mappings change. *)
var
  GPlans: TDictionary<string, TOrmPlan>;
  GPlansGeneration: Int;
  GPlansLock: TDbLock;

function OrmPlanOf(Entity: TObject): TOrmPlan;
var
  Name: string;
  Generation: Int;
begin
  Name := LowerCase(Entity.ClassName);
  Result := nil;
  GPlansLock.Lock();
  try
    Generation := OrmMappingGeneration();
    if (GPlans = nil) or (GPlansGeneration <> Generation) then
    begin
      GPlans := TDictionary<string, TOrmPlan>.Create();
      GPlansGeneration := Generation;
    end;
    if not GPlans.TryGetValue(Name, Result) then
      Result := nil;
  finally
    GPlansLock.Unlock();
  end;
  if Result <> nil then
    Exit;
  Result := BuiltPlan(Entity);
  if Result = nil then
    Exit;
  GPlansLock.Lock();
  try
    { built from the mappings as they were when the work began: kept only if they still are }
    if (GPlansGeneration = Generation) and (OrmMappingGeneration() = Generation) then
      GPlans[Name] := Result;
  finally
    GPlansLock.Unlock();
  end;
end;

(* The queries already read, by their text: reading one is tokens and a tree, and the tree does
   not change once it is built, so the same text is read once for every thread. At most
   MaxParsedQueries are kept: a program that writes values into its texts (where a parameter
   belongs) makes a new text at every call, and those are read each time as before. *)
const
  MaxParsedQueries = 512;

var
  GQueries: TDictionary<string, THqlStatement>;

function ParsedQuery(const Text: string): THqlStatement;
begin
  Result := nil;
  GPlansLock.Lock();
  try
    if GQueries = nil then
      GQueries := TDictionary<string, THqlStatement>.Create();
    if not GQueries.TryGetValue(Text, Result) then
      Result := nil;
  finally
    GPlansLock.Unlock();
  end;
  if Result <> nil then
    Exit;
  Result := HqlParse(Text);
  GPlansLock.Lock();
  try
    if GQueries.Count < MaxParsedQueries then
      GQueries[Text] := Result;
  finally
    GPlansLock.Unlock();
  end;
end;

procedure OrmCheckLinks(Found: TOrmPlan);
var
  Index: Int;
  Link: TOrmLink;
  Related: TOrmPlan;
  RelatedClass: TOrmClass;
  Match: TOrmColumn;
begin
  for Index := 0 to Found.Links.Count - 1 do
  begin
    Link := Found.Links[Index];
    Related := RelatedPlan(Found, Link, RelatedClass);
    if Link.ForeignKey and (LowerCase(Found.Database) <> LowerCase(Related.Database)) then
      raise OrmFault('foreign-key-database', [Found.TypeName, Link.Nested.Name, Found.Database, Related.TypeName, Related.Database]);
    if not Link.IsList then
    begin
      { the column of the link holds the key of the linked object: the same kind, number or text }
      if Found.ColumnOf(Link.By).Prop.Kind <> Related.Key.Prop.Kind then
        raise OrmFault('link-kind', [Found.TypeName, Link.Nested.Name, Link.By, Related.TypeName]);
      Continue;
    end;
    if Link.Through = '' then
    begin
      Match := Related.ColumnOf(Link.By);
      if (Match = nil) or ((Match.Prop.Kind <> okInteger) and (Match.Prop.Kind <> okText)) then
        raise OrmFault('link-not-key-of', [Found.TypeName, Link.Nested.Name, Link.By, Related.TypeName]);
      if Match.Prop.Kind <> Found.Key.Prop.Kind then
        raise OrmFault('link-kind-of', [Found.TypeName, Link.Nested.Name, Link.By, Related.TypeName]);
    end;
    if (Link.OrderBy <> '') and (Related.ColumnOf(Link.OrderBy) = nil) then
      raise OrmFault('order-not-column', [Found.TypeName, Link.Nested.Name, Link.OrderBy, Related.TypeName]);
  end;
  { the queries with a name: classes, properties and types, with no database }
  for Index := 0 to Found.Queries.Count - 1 do
    try
      TOrmHql.CreateToCheck(Found, Found.Queries[Index]).Check();
    except
      on E: EOrmMapping do
        raise OrmFault('named-query', [Found.TypeName, Found.QueryNames[Index], E.Message]);
    end;
end;

{ The plan of a class, read from its mapping and checked: the work OrmPlanOf does once. }
function BuiltPlan(Entity: TObject): TOrmPlan;
var
  Nested: TList<TOrmNested>;
  Wanted: TOrmAssociation;
  Link: TOrmLink;
  Match: TOrmColumn;
  Declared: TOrmMapping;
  Properties: TList<TOrmProperty>;
  Named: TList<String>;
  Found: TOrmProperty;
  Item: TOrmColumn;
  Index, Other: Int;
  Title, KeyName: string;
  Described: TOrmClass;
  Given: TObject;
  Converter: TOrmConverter;
begin
  Result := nil;
  Title := Entity.ClassName;
  Described := OrmClassNamed(Title);
  if Described = nil then
    raise Exception.Create(OrmFaultText('not-described', [Title]));
  Declared := TOrmMapping.Create();
  Described.Declare(Entity, Declared);
  Declared.ReplaceWith(OrmDeclaredMapping(Entity.ClassName));
  if Declared.TableName() = '' then
    Exit;
  if not OrmIsSqlName(Declared.TableName()) then
    raise OrmFault('bad-table-name', [Title, Declared.TableName()]);
  if Declared.DatabaseName() = '' then
    raise OrmFault('no-database', [Title, Declared.TableName()]);
  { the published ones and those of the public section: for a table both are columns }
  Properties := Described.Properties;
  { what the mapping names must exist }
  Named := Declared.Named();
  for Index := 0 to Named.Count - 1 do
    if Described.PropertyNamed(Named[Index]) = nil then
      raise OrmFault('no-such-property', [Title, Named[Index]]);
  Nested := Described.Nested;
  Result := TOrmPlan.Create();
  Result.TypeName := Title;
  Result.Table := Declared.TableName();
  Result.Database := Declared.DatabaseName();
  Result.Columns := TList<TOrmColumn>.Create();
  Result.Key := nil;
  KeyName := LowerCase(Declared.KeyName());
  for Index := 0 to Properties.Count - 1 do
  begin
    Found := Properties[Index];
    if Declared.IsSkipped(Found.Name) then
      Continue;
    { with OnlyListed only the key and what the mapping lists are columns }
    if Declared.IsOnlyListed() and not Declared.IsListed(Found.Name) and (Found.LowerName <> KeyName) then
      Continue;
    { a read-only property is computed: it has no column, unless it is declared }
    if not Found.Writable then
    begin
      if (Declared.ColumnOf(Found.Name) <> '') or Declared.HasLength(Found.Name) or Declared.IsNotNull(Found.Name)
        or Declared.IsUnique(Found.Name) then
        raise OrmFault('read-only-column', [Title, Found.Name]);
      Continue;
    end;
    if Found.Kind = okOther then
      raise OrmFault('unstorable-type', [Title, Found.Name]);
    { a converter stands between the property and its column: from here on the plan holds the
      property as the table sees it. An enumeration always has one: by name unless it is said }
    Given := Declared.ConverterOf(Found.Name);
    Converter := nil;
    if Given <> nil then
    begin
      if not (Given is TOrmConverter) then
        raise OrmFault('converter-not', [Title, Found.Name]);
      Converter := TOrmConverter(Given);
    end
    else if Declared.EnumFormOf(Found.Name) <> '' then
    begin
      if Found.Kind <> okEnum then
        raise OrmFault('enum-not', [Title, Found.Name]);
      if Declared.EnumFormOf(Found.Name) = 'number' then
        Converter := TOrmEnumByNumber.Create()
      else
        Converter := TOrmEnumByName.Create();
    end
    else if Found.Kind = okEnum then
      Converter := TOrmEnumByName.Create();
    if Converter <> nil then
    begin
      if (Converter.ColumnKind() = okOther) or (Converter.ColumnKind() = okEnum) then
        raise OrmFault('converter-kind', [Title, Found.Name]);
      if Declared.TrueTextOf(Found.Name) <> '' then
        raise OrmFault('converter-and-texts', [Title, Found.Name]);
      Found := OrmConverted(Found, Converter);
    end;
    Item := TOrmColumn.Create();
    Item.Prop := Found;
    Item.Column := Declared.ColumnOf(Found.Name);
    if Item.Column = '' then
      Item.Column := OrmColumnName(Found.Name);
    Item.Title := Title + '.' + Found.Name;
    Item.EmptyIsNull := Declared.IsEmptyNull(Found.Name);
    Item.Formula := FormulaSql(Declared.FormulaOf(Found.Name));
    Item.TrueText := Declared.TrueTextOf(Found.Name);
    Item.FalseText := Declared.FalseTextOf(Found.Name);
    if (Item.TrueText <> '') or (Item.FalseText <> '') then
      if (Found.Kind <> okBoolean) or (Item.TrueText = '') or (Item.FalseText = '') or (Item.TrueText = Item.FalseText) then
        raise OrmFault('boolean-texts', [Title, Found.Name]);
    Item.MaxLength := Declared.LengthOf(Found.Name);
    Item.NotNull := Declared.IsNotNull(Found.Name);
    Item.Unique := Declared.IsUnique(Found.Name);
    if (Item.Formula <> '') and (Declared.HasLength(Found.Name) or Item.NotNull or Item.Unique) then
      raise OrmFault('constraint-computed', [Title, Found.Name]);
    if Declared.HasLength(Found.Name) then
    begin
      if (Found.Kind <> okText) and (Item.TrueText = '') then
        raise OrmFault('length-not-text', [Title, Found.Name]);
      if Item.MaxLength < 1 then
        raise OrmFault('length-too-short', [Title, Found.Name, IntToStr(Item.MaxLength)]);
    end;
    if not OrmIsSqlName(Item.Column) then
      raise OrmFault('bad-column-name', [Title, Item.Column, Found.Name]);
    for Other := 0 to Result.Columns.Count - 1 do
      if LowerCase(Result.Columns[Other].Column) = LowerCase(Item.Column) then
        raise OrmFault('same-column', [Title, Result.Columns[Other].Prop.Name, Found.Name, Item.Column]);
    Result.Columns.Add(Item);
    if Found.LowerName = KeyName then
      Result.Key := Item;
  end;
  if Result.Key = nil then
    raise OrmFault('key-not-writable', [Title, Declared.KeyName()]);
  { the associations: the object or list property must exist and be writable; for an object
    the link is an integer column of this class (for a list it belongs to the other: OrmCheckLinks) }
  Result.Links := TList<TOrmLink>.Create();
  for Index := 0 to Declared.Associations().Count - 1 do
  begin
    Wanted := Declared.Associations()[Index];
    Link := TOrmLink.Create();
    Link.Nested := nil;
    for Other := 0 to Nested.Count - 1 do
      if Nested[Other].LowerName = LowerCase(Wanted.PropertyName) then
        Link.Nested := Nested[Other];
    if Link.Nested = nil then
      raise OrmFault('no-such-link', [Title, Wanted.PropertyName]);
    if Link.Nested.IsList <> Wanted.IsList then
    begin
      if Wanted.IsList then
        raise OrmFault('object-not-list', [Title, Link.Nested.Name])
      else
        raise OrmFault('list-not-object', [Title, Link.Nested.Name]);
    end;
    if not Link.Nested.Writable then
      raise OrmFault('link-read-only', [Title, Link.Nested.Name]);
    Link.By := Wanted.By;
    Link.OrderBy := Wanted.OrderBy;
    Link.IsList := Wanted.IsList;
    Link.Cascade := Wanted.Cascade;
    Link.Orphans := Wanted.Orphans;
    Link.ForeignKey := Declared.HasForeignKey(Wanted.PropertyName);
    Link.Through := Wanted.Through;
    Link.OwnColumn := Wanted.OwnColumn;
    Link.OtherColumn := Wanted.OtherColumn;
    if Link.Through <> '' then
    begin
      if not OrmIsSqlName(Link.Through) or not OrmIsSqlName(Link.OwnColumn) or not OrmIsSqlName(Link.OtherColumn) then
        raise OrmFault('bad-through', [Title, Link.Nested.Name]);
      if (Link.Cascade <> '') or Link.Orphans then
        raise OrmFault('through-no-cascade', [Title, Link.Nested.Name]);
    end;
    if not Link.IsList and (Link.Cascade = 'all') then
      raise OrmFault('reference-cascade', [Title, Link.Nested.Name]);
    if Link.Orphans and (not Link.IsList or (Link.Cascade = '')) then
      raise OrmFault('orphans-need-list', [Title, Link.Nested.Name]);
    if not Link.IsList then
    begin
      Match := Result.ColumnOf(Link.By);
      if (Match = nil) or ((Match.Prop.Kind <> okInteger) and (Match.Prop.Kind <> okText)) then
        raise OrmFault('link-not-key', [Title, Link.Nested.Name, Link.By]);
    end;
    Result.Links.Add(Link);
  end;
  for Index := 0 to Declared.ForeignKeyNames().Count - 1 do
    if Result.LinkOf(Declared.ForeignKeyNames()[Index]) = nil then
      raise OrmFault('foreign-key-not-link', [Title, Declared.ForeignKeyNames()[Index]]);
  for Index := 0 to Declared.FormulaNames().Count - 1 do
    if Result.ColumnOf(Declared.FormulaNames()[Index]) = nil then
      raise OrmFault('no-such-property', [Title, Declared.FormulaNames()[Index]]);
  { what is computed cannot be what rows are found or linked by }
  if Result.Key.Formula <> '' then
    raise OrmFault('formula-not-stored', [Title, Result.Key.Prop.Name]);
  for Index := 0 to Result.Links.Count - 1 do
    if not Result.Links[Index].IsList and (Result.ColumnOf(Result.Links[Index].By).Formula <> '') then
      raise OrmFault('formula-not-stored', [Title, Result.Links[Index].By]);
  if Result.Key.EmptyIsNull then
    raise OrmFault('key-nullable', [Title, Result.Key.Prop.Name]);
  if (Result.Key.Prop.Kind <> okInteger) and (Result.Key.Prop.Kind <> okText) then
    raise OrmFault('key-kind', [Title, Result.Key.Prop.Name]);
  Result.ReadOnly := Declared.IsReadOnly();
  Result.Where := '';
  Result.Version := nil;
  if Declared.VersionName() <> '' then
  begin
    Result.Version := Result.ColumnOf(Declared.VersionName());
    if (Result.Version = nil) or (Result.Version.Prop.Kind <> okInteger) or (Result.Version = Result.Key)
        or Result.Version.EmptyIsNull or (Result.Version.Formula <> '') then
      raise OrmFault('version-not-integer', [Title, Declared.VersionName()]);
  end;
  { the queries with a name are read here; their names and types are checked with the links,
    when the other classes are known (OrmCheckLinks) }
  Result.QueryNames := TList<String>.Create();
  Result.Queries := TList<THqlStatement>.Create();
  for Index := 0 to Declared.QueryNames().Count - 1 do
  begin
    try
      Result.Queries.Add(HqlParse(Declared.QueryTexts()[Index]));
    except
      on E: EOrmMapping do
        raise OrmFault('named-query', [Title, Declared.QueryNames()[Index], E.Message]);
    end;
    Result.QueryNames.Add(Declared.QueryNames()[Index]);
  end;
  { the fixed filter: a condition of the query language on the class alone, read and checked here }
  if Declared.WhereText() <> '' then
  begin
    Title := 'from ' + Result.TypeName + ' where ' + Declared.WhereText();
    try
      Result.Where := TOrmHql.CreateToCheck(Result, HqlParse(Title)).FilterSql();
    except
      on E: EOrmMapping do
        raise OrmFault('where-filter', [Result.TypeName, Title, E.Message]);
    end;
  end;
end;

constructor TOrmEntityDao.CreateFor(Database: TOrmDatabase; const TypeName: string);
begin
  inherited Create(Database);
  FTypeName := TypeName;
end;

constructor TOrmSession.Create(Database: TOrmDatabase);
begin
  FDatabase := Database;
  FDaos := TOrderedDictionary<string, TOrmDao>.Create();
end;

function TOrmSession.DaoOf(const TypeName: string): TOrmDao;
var
  Described: TOrmClass;
begin
  Result := nil;
  if FDaos.TryGetValue(LowerCase(TypeName), Result) then
    Exit;
  Described := OrmClassNamed(TypeName);
  if Described = nil then
    raise OrmFault('session-no-class', [TypeName]);
  Result := TOrmEntityDao.CreateFor(FDatabase, Described.TypeName());
  FDaos.Add(LowerCase(TypeName), Result);
end;

function TOrmSession.DaoOfEntity(Entity: TObject; const What: string): TOrmDao;
begin
  if Entity = nil then
    raise OrmFault('no-entity', ['Session', What]);
  Result := DaoOf(Entity.ClassName);
end;

function TOrmSession.CreateQuery(const Text: string): TOrmHql;
var
  Statement: THqlStatement;
begin
  Statement := ParsedQuery(Text);
  if OrmClassNamed(Statement.EntityName) = nil then
    raise OrmFault('hql-unknown-class', [IntToStr(Statement.ClassPosition + 1), Statement.EntityName]);
  Result := DaoOf(Statement.EntityName).CreateQueryFor(Statement);
end;

function TOrmSession.NamedQuery(const TypeName, Name: string): TOrmHql;
begin
  Result := DaoOf(TypeName).NamedQuery(Name);
end;

procedure TOrmSession.FormulaParam(const Name: string; Kind: TOrmKind; const Value: TOrmValue);
begin
  OrmIdentityMapOf(FDatabase).SetFormulaValue(Name, Kind, Value);
end;

procedure TOrmSession.FormulaInteger(const Name: string; Value: Int64);
begin
  FormulaParam(Name, okInteger, OrmInteger(Value));
end;

procedure TOrmSession.FormulaText(const Name, Value: string);
begin
  FormulaParam(Name, okText, OrmText(Value));
end;

procedure TOrmSession.FormulaDate(const Name: string; const Value: TDate);
begin
  FormulaParam(Name, okDate, OrmDate(Value));
end;

procedure TOrmDao.FormulaParam(const Name: string; Kind: TOrmKind; const Value: TOrmValue);
begin
  Entities().SetFormulaValue(Name, Kind, Value);
end;

procedure TOrmDao.FormulaInteger(const Name: string; Value: Int64);
begin
  FormulaParam(Name, okInteger, OrmInteger(Value));
end;

procedure TOrmDao.FormulaText(const Name, Value: string);
begin
  FormulaParam(Name, okText, OrmText(Value));
end;

procedure TOrmDao.FormulaDate(const Name: string; const Value: TDate);
begin
  FormulaParam(Name, okDate, OrmDate(Value));
end;

function TOrmSession.Get(const TypeName: string; Key: Int64): TObject;
begin
  Result := DaoOf(TypeName).Find(Key);
end;

function TOrmSession.Require(const TypeName: string; Key: Int64): TObject;
begin
  Result := DaoOf(TypeName).Require(Key);
end;

function TOrmSession.GetByText(const TypeName, KeyText: string): TObject;
begin
  Result := DaoOf(TypeName).FindByText(KeyText);
end;

function TOrmSession.RequireByText(const TypeName, KeyText: string): TObject;
begin
  Result := DaoOf(TypeName).RequireByText(KeyText);
end;

function TOrmSession.Persist(Entity: TObject): Int64;
begin
  Result := DaoOfEntity(Entity, 'Persist').Persist(Entity);
end;

procedure TOrmSession.Remove(Entity: TObject);
begin
  DaoOfEntity(Entity, 'Remove').Remove(Entity);
end;

function TOrmSession.Refresh(Entity: TObject): Boolean;
begin
  Result := DaoOfEntity(Entity, 'Refresh').Refresh(Entity);
end;

procedure TOrmSession.Evict(Entity: TObject);
begin
  DaoOfEntity(Entity, 'Evict').Evict(Entity);
end;

function TOrmSession.Contains(Entity: TObject): Boolean;
begin
  Result := DaoOfEntity(Entity, 'Contains').Contains(Entity);
end;

function TOrmSession.Need(Entity: TObject; const PropertyName: string): Int;
begin
  Result := DaoOfEntity(Entity, 'Need').Need(Entity, PropertyName);
end;

function TOrmSession.Flush: Int;
begin
  Result := OrmIdentityMapOf(FDatabase).Flush(FDatabase, '');
end;

procedure TOrmSession.Clear;
begin
  OrmIdentityMapOf(FDatabase).Clear();
end;

function TOrmSession.Count: Int;
begin
  Result := OrmIdentityMapOf(FDatabase).Count();
end;

function TOrmSession.Unwritten: string;
begin
  Result := OrmIdentityMapOf(FDatabase).Unwritten();
end;

function TOrmEntityDao.NewEntity: TObject;
var
  Described: TOrmClass;
begin
  Described := OrmClassNamed(FTypeName);
  if Described = nil then
    raise Exception.Create(OrmFaultText('not-described', [FTypeName]));
  Result := Described.NewObject();
end;

constructor TOrmDao.Create(Database: TOrmDatabase);
begin
  FDatabase := Database;
end;

function TOrmDao.Db: TOrmDatabase;
begin
  Result := FDatabase;
end;

function TOrmDao.Title: string;
begin
  Result := Self.ClassName;
end;

function TOrmDao.Plan: TOrmPlan;
var
  Sample: TObject;
begin
  if FPlan = nil then
  begin
    Sample := NewEntity();
    FPlan := OrmPlanOf(Sample);
    if FPlan = nil then
      raise OrmFault('dao-no-table', [Title(), Sample.ClassName]);
  end;
  Result := FPlan;
end;

procedure TOrmDao.NeedSameClass(Entity: TObject; const What: string);
begin
  if Entity = nil then
    raise OrmFault('no-entity', [Title(), What]);
  if Entity.ClassName <> Plan().TypeName then
    raise OrmFault('other-class', [Title(), What, Plan().TypeName, Entity.ClassName]);
end;

{ A key as the library keeps it: the digits of a number, or the text itself; '' means none (the
  number zero, the empty text). One path for the two kinds of key. }
function OrmKeyText(Kind: TOrmKind; const Value: TOrmValue): string;
begin
  if Kind = okText then
    Result := Value.Text
  else if Value.IntValue = 0 then
    Result := ''
  else
    Result := IntToStr(Value.IntValue);
end;

function OrmKeyValue(Kind: TOrmKind; const Key: string): TOrmValue;
begin
  if Kind = okText then
    Result := OrmText(Key)
  else if Key = '' then
    Result := OrmInteger(0)
  else
    Result := OrmInteger(StrToInt64(Key));
end;

{ The key, or the link, that Entity holds in the property of Column. }
function OrmKeyOf(Entity: TObject; Column: TOrmColumn): string;
begin
  Result := OrmKeyText(Column.Prop.Kind, OrmLoad(Entity, Column.Prop));
end;

{ A key to a parameter of the main statement, as the column wants it. }
procedure BindKey(Db: TOrmDatabase; const Param: string; Column: TOrmColumn; const Key: string);
begin
  if Column.Prop.Kind = okText then
    Db.ParamText(Param, Key)
  else if Key = '' then
    Db.ParamInteger(Param, 0)
  else
    Db.ParamInteger(Param, StrToInt64(Key));
end;

function TOrmDao.KeyOf(Entity: TObject): string;
begin
  Result := OrmKeyOf(Entity, Plan().Key);
end;

{ A value to a parameter of the main statement of Db, according to the type of the property. }
procedure BindKind(Db: TOrmDatabase; const Param: string; Kind: TOrmKind; const Value: TOrmValue; const What: string);
begin
  case Kind of
    okInteger: Db.ParamInteger(Param, Value.IntValue);
    okBoolean: Db.ParamBoolean(Param, Value.IntValue <> 0);
    okFloat: Db.ParamFloat(Param, Value.FloatValue);
    okText: Db.ParamText(Param, Value.Text);
    { the zero date (a property never assigned) is sent as NULL: the session does it }
    okDate: Db.ParamDate(Param, Value.Date);
    okTime: Db.ParamTime(Param, Value.Time);
    okDateTime: Db.ParamDateTime(Param, Value.DateTime);
    okInstant: Db.ParamInstant(Param, Value.Instant);
  end;
end;

{ How a column is stored: a Boolean with its two texts is a text. }
function StoredKind(Column: TOrmColumn): TOrmKind;
begin
  if Column.TrueText <> '' then
    Result := okText
  else
    Result := Column.Prop.Kind;
end;

function StoredValue(Column: TOrmColumn; const Value: TOrmValue): TOrmValue;
begin
  if Column.TrueText = '' then
    Result := Value
  else if Value.IntValue <> 0 then
    Result := OrmText(Column.TrueText)
  else
    Result := OrmText(Column.FalseText);
end;

{ A column of the current row as the property wants it. False if it is NULL. A text that is not
  the "true" one reads as false. }
function ReadColumn(Db: TOrmDatabase; const Name: string; Column: TOrmColumn; out Value: TOrmValue): Boolean;
begin
  if Column.TrueText = '' then
    Exit(Db.Read(Name, Column.Prop.Kind, Value));
  Result := Db.Read(Name, okText, Value);
  if Result then
    Value := OrmBoolean(Value.Text = Column.TrueText);
end;

procedure NeedWritable(Plan: TOrmPlan; const What: string);
begin
  if Plan.ReadOnly then
    raise OrmFault('read-only-class', [Plan.TypeName, What]);
end;

{ The property of Entity stored in Column, to the parameter Param. }
procedure BindColumn(Db: TOrmDatabase; const TypeName, Param: string; Entity: TObject; Column: TOrmColumn);
var
  Value: TOrmValue;
begin
  Value := OrmLoad(Entity, Column.Prop);
  if Column.EmptyIsNull and (((Column.Prop.Kind = okText) and (Value.Text = ''))
    or (((Column.Prop.Kind = okInteger) or (Column.Prop.Kind = okBoolean)) and (Value.IntValue = 0))
    or ((Column.Prop.Kind = okFloat) and (Value.FloatValue = 0))) then
  begin
    Db.ParamNull(Param);
    Exit;
  end;
  BindKind(Db, Param, StoredKind(Column), StoredValue(Column, Value), TypeName + '.' + Column.Prop.Name);
end;

{ The value of a property as text, to compare how it was with how it is. }
function ValueText(Kind: TOrmKind; const Value: TOrmValue; const What: string): string;
begin
  case Kind of
    okInteger, okBoolean: Result := IntToStr(Value.IntValue);
    okFloat: Result := FloatToStr(Value.FloatValue);
    okText: Result := 't' + Value.Text;
    okDate: Result := Value.Date.ToString();
    okTime: Result := Value.Time.ToString();
    okDateTime: Result := Value.DateTime.ToString();
    okInstant: Result := IntToStr(Value.Instant.ToUnixMillis());
  else
    Result := '';
  end;
end;

{ A new row for Entity in the table of Plan; with a zero key the database gives the number, and
  the object receives it. Returns the key, as the library keeps it. }
function InsertRow(Db: TOrmDatabase; Plan: TOrmPlan; Entity: TObject): string;
var
  Index, Position: Int;
  Names, Marks: string;
  WithKey: Boolean;
  Column: TOrmColumn;
  Number: Int64;
begin
  NeedWritable(Plan, 'Save');
  Result := OrmKeyOf(Entity, Plan.Key);
  { with a zero key the column is not written: the database gives the number }
  WithKey := Result <> '';
  { a text key is given by the program: the database does not choose one }
  if not WithKey and (Plan.Key.Prop.Kind = okText) then
    raise OrmFault('key-missing', [Plan.TypeName, Plan.Key.Prop.Name]);
  Names := '';
  Marks := '';
  Position := 0;
  for Index := 0 to Plan.Columns.Count - 1 do
  begin
    Column := Plan.Columns[Index];
    if ((Column = Plan.Key) and not WithKey) or (Column.Formula <> '') then
      Continue;
    if Position > 0 then
    begin
      Names := Names + ', ';
      Marks := Marks + ', ';
    end;
    Names := Names + Column.Column;
    Marks := Marks + ':p' + IntToStr(Index);
    Position := Position + 1;
  end;
  try
    PrepareSql(Db, Plan.Database, 'insert into ' + Plan.Table + ' (' + Names + ') values (' + Marks + ')');
    for Index := 0 to Plan.Columns.Count - 1 do
    begin
      Column := Plan.Columns[Index];
      if ((Column = Plan.Key) and not WithKey) or (Column.Formula <> '') then
        Continue;
      BindColumn(Db, Plan.TypeName, 'p' + IntToStr(Index), Entity, Column);
    end;
    Db.Execute();
    if not WithKey then
    begin
      Number := Db.LastId(Plan.Database);
      OrmStore(Entity, Plan.Key.Prop, OrmInteger(Number));
      Result := IntToStr(Number);
    end;
  except
    on E: Exception do
    begin
      Db.Translate(E);
      raise;
    end;
  end;
end;

procedure TOrmDao.Bind(const Param: string; Entity: TObject; Column: TOrmColumn);
begin
  BindColumn(Db(), Plan().TypeName, Param, Entity, Column);
end;

procedure TOrmDao.BindValue(const Param: string; Kind: TOrmKind; const Value: TOrmValue; const What: string);
begin
  BindKind(Db(), Param, Kind, Value, What);
end;

procedure TOrmDao.DefaultOrder(Into: TOrmExample);
begin
end;

function TOrmDao.ColumnFor(const PropertyName, What: string): TOrmColumn;
begin
  Result := Plan().ColumnOf(PropertyName);
  if Result = nil then
    raise OrmFault('no-column-for', [Title(), What, Plan().TypeName, PropertyName]);
end;

{ A condition on a column; the value, if any, goes among those to bind. "Contains" does not use
  like: the % and _ signs inside the searched text would remain wildcards, and the escape clause
  does not accept a parameter everywhere. Each database has its own function that tells where a
  text is inside another. }
constructor TOrmQuery.Create;
begin
  Joined := False;
  Tables := TList<THqlTable>.Create();
  Aliases := 1;
  Kept := TList<String>.Create();
  OrderKept := TList<String>.Create();
end;

function TOrmQuery.MainPrefix: string;
begin
  if Joined then
    Result := 't0.'
  else
    Result := '';
end;

function TOrmQuery.PrefixOf(Table: THqlTable): string;
begin
  if Table = Tables[0] then
    Result := MainPrefix()
  else
    Result := Table.Alias + '.';
end;

function TOrmQuery.Keeps(const LinkPath: string; Use: TOrmUse): Boolean;
begin
  if Use = ouOrder then
    Result := OrderKept.IndexOf(LowerCase(LinkPath)) >= 0
  else
    Result := Kept.IndexOf(LowerCase(LinkPath)) >= 0;
end;

{ The names of a path: 'Author.Country.Name' gives three. }
function PathNames(const Path: string): TList<String>;
var
  Rest: string;
  Dot: Int;
begin
  Result := TList<String>.Create();
  Rest := Path;
  Dot := Pos('.', Rest);
  while Dot >= 0 do
  begin
    Result.Add(Copy(Rest, 0, Dot));
    Rest := Copy(Rest, Dot + 1, Length(Rest) - Dot - 1);
    Dot := Pos('.', Rest);
  end;
  Result.Add(Rest);
end;

{ A property with a column, by its name; 'id' is the key whatever its name. }
function NamedColumn(Plan: TOrmPlan; const Name: string): TOrmColumn;
begin
  Result := Plan.ColumnOf(Name);
  if (Result = nil) and (LowerCase(Name) = 'id') then
    Result := Plan.Key;
end;

{ Where a link of a path with dots leads, joined if it was not: with an inner join, as in HQL, or, with
  KeepRows, with one that loses no row of the owner. The one rule of the written queries and of the criteria.
  Aliases: the number of the next alias. }
function JoinedTable(Tables: TList<THqlTable>; Parent: THqlTable; Link: TOrmLink; KeepRows: Boolean; var Aliases: Int): THqlTable;
const
  LeftWord = ' left join ';
var
  Index: Int;
  Path, Word: string;
  RelatedClass: TOrmClass;
begin
  Path := Parent.Alias + '.' + Link.Nested.LowerName;
  for Index := 0 to Tables.Count - 1 do
    if (Tables[Index].Path = Path) and not Tables[Index].IsLeft then
      Exit(Tables[Index]);
  for Index := 0 to Tables.Count - 1 do
    if Tables[Index].Path = Path then
    begin
      if KeepRows then
        Exit(Tables[Index]);
      { joined for a path that loses no row, and now for one that does: one join, the inner one. A "left join"
        written in the query stays what it says, and the path has a join of its own }
      if not Tables[Index].Declared then
      begin
        Result := Tables[Index];
        Result.JoinSql := ' join ' + Copy(Result.JoinSql, Length(LeftWord), Length(Result.JoinSql) - Length(LeftWord));
        Result.IsLeft := False;
        Result.MayMiss := False;
        Exit;
      end;
    end;
  Result := THqlTable.Create();
  Result.Path := Path;
  Result.Name := '';
  Result.Alias := 't' + IntToStr(Aliases);
  Aliases := Aliases + 1;
  Result.Plan := RelatedPlan(Parent.Plan, Link, RelatedClass);
  Result.RelatedClass := RelatedClass;
  Result.Parent := Parent;
  Result.Link := Link;
  Result.Fetched := False;
  Result.MayMiss := KeepRows;
  Result.IsLeft := KeepRows;
  Result.Many := Parent.Many;
  Word := ' join ';
  if KeepRows then
    Word := LeftWord;
  Result.JoinSql := Word + Result.Plan.Table + ' ' + Result.Alias + ' on ' + Result.Alias + '.' + Result.Plan.Key.Column
    + ' = ' + Parent.Alias + '.' + Parent.Plan.ColumnOf(Link.By).Column + OrmAndFilter(Result.Plan, Result.Alias + '.');
  Tables.Add(Result);
end;

function TOrmDao.MayJoin(const PropertyName: string): Boolean;
begin
  Result := (Pos('.', PropertyName) >= 0) or ((Plan().ColumnOf(PropertyName) = nil) and (Plan().LinkOf(PropertyName) <> nil));
end;

function TOrmDao.LinkToCross(Source: TOrmPlan; const LinkName, What, Path: string): TOrmLink;
begin
  Result := Source.LinkOf(LinkName);
  if Result = nil then
    raise OrmFault('path-no-link', [Title(), What, Path, Source.TypeName, LinkName]);
  if Result.IsList then
    raise OrmFault('path-through-list', [Title(), What, Path, LinkName]);
end;

procedure TOrmDao.AddKept(Example: TOrmExample; Into: TList<String>);
var
  Index, Step: Int;
  Names: TList<String>;
  Source: TOrmPlan;
  RelatedClass: TOrmClass;
  LinkPath: string;
begin
  for Index := 0 to Example.LeftJoins().Count - 1 do
  begin
    Names := PathNames(Example.LeftJoins()[Index]);
    Source := Plan();
    LinkPath := '';
    for Step := 0 to Names.Count - 1 do
    begin
      Source := RelatedPlan(Source, LinkToCross(Source, Names[Step], 'LeftJoin', Example.LeftJoins()[Index]), RelatedClass);
      if Step > 0 then
        LinkPath := LinkPath + '.';
      LinkPath := LinkPath + LowerCase(Names[Step]);
      if Into.IndexOf(LinkPath) < 0 then
        Into.Add(LinkPath);
    end;
  end;
end;

function TOrmDao.QueryFor(Example: TOrmExample; const OtherProperty: string): TOrmQuery;
var
  Index: Int;
  Main: THqlTable;
begin
  Result := TOrmQuery.Create();
  Main := THqlTable.Create();
  Main.Alias := 't0';
  Main.Plan := Plan();
  Result.Tables.Add(Main);
  Result.Joined := MayJoin(OtherProperty);
  if Example <> nil then
  begin
    if (Example.Fetches().Count > 0) or Example.NamesLinks() then
      Result.Joined := True;
    AddKept(Example, Result.Kept);
    AddKept(Example, Result.OrderKept);
  end;
  Result.Order := Example;
  if (Example = nil) or (Example.Orders().Count = 0) then
  begin
    Result.Order := TOrmExample.Create(nil);
    DefaultOrder(Result.Order);
    AddKept(Result.Order, Result.OrderKept);
  end;
  for Index := 0 to Result.Order.Orders().Count - 1 do
    if MayJoin(Result.Order.Orders()[Index].PropertyName) then
      Result.Joined := True;
end;

function TOrmDao.MainTarget(Query: TOrmQuery; Column: TOrmColumn): TOrmTarget;
begin
  Result := TOrmTarget.Create();
  Result.Column := Column;
  Result.SqlName := OrmColumnSql(Column, Query.MainPrefix());
  Result.TypeName := Plan().TypeName;
end;

function TOrmDao.TargetFor(Query: TOrmQuery; const PropertyName, What: string; Use: TOrmUse): TOrmTarget;
var
  Names: TList<String>;
  Step, Last: Int;
  LinkPath: string;
  Current: THqlTable;
  Link: TOrmLink;
  Related: TOrmPlan;
  RelatedClass: TOrmClass;

  { The key of what the link leads to is the column of the link: no join. }
  procedure TakeLinkColumn;
  begin
    Result.Column := Related.Key;
    Result.SqlName := Query.PrefixOf(Current) + Current.Plan.ColumnOf(Link.By).Column;
    Result.TypeName := Related.TypeName;
  end;

begin
  Names := PathNames(PropertyName);
  Last := Names.Count - 1;
  Current := Query.Tables[0];
  LinkPath := '';
  Result := TOrmTarget.Create();
  for Step := 0 to Last - 1 do
  begin
    Link := LinkToCross(Current.Plan, Names[Step], What, PropertyName);
    if Step = Last - 1 then
    begin
      Related := RelatedPlan(Current.Plan, Link, RelatedClass);
      if NamedColumn(Related, Names[Last]) = Related.Key then
      begin
        TakeLinkColumn();
        Exit;
      end;
    end;
    if Step > 0 then
      LinkPath := LinkPath + '.';
    LinkPath := LinkPath + Names[Step];
    Current := JoinedTable(Query.Tables, Current, Link, Query.Keeps(LinkPath, Use), Query.Aliases);
  end;
  Result.Column := NamedColumn(Current.Plan, Names[Last]);
  if Result.Column = nil then
  begin
    { a linked object stands for its key, but there is nothing to sum in a key }
    Link := Current.Plan.LinkOf(Names[Last]);
    if (Link = nil) or Link.IsList or (Use = ouSum) then
      raise OrmFault('no-column-for', [Title(), What, Current.Plan.TypeName, Names[Last]]);
    Related := RelatedPlan(Current.Plan, Link, RelatedClass);
    if Use = ouCriterion then
    begin
      TakeLinkColumn();
      Exit;
    end;
    { ordered or grouped by: those with no such object have a place too, as in the query language }
    Current := JoinedTable(Query.Tables, Current, Link, True, Query.Aliases);
    Result.Column := Related.Key;
  end;
  Result.SqlName := OrmColumnSql(Result.Column, Query.PrefixOf(Current));
  Result.TypeName := Current.Plan.TypeName;
end;

procedure TOrmDao.JoinForOrder(Query: TOrmQuery; const FirstProperty: string);
var
  Index: Int;

  procedure JoinFor(const PropertyName: string);
  var
    Names: TList<String>;
    Dot: Int;
  begin
    if Pos('.', PropertyName) < 0 then
      Exit;
    { what LeftJoin keeps loses nothing: a count does without it }
    Names := PathNames(PropertyName);
    Dot := Length(PropertyName) - Length(Names[Names.Count - 1]) - 1;
    if not Query.Keeps(Copy(PropertyName, 0, Dot), ouOrder) then
      TargetFor(Query, PropertyName, OrmFaultText('word-order', ['']), ouOrder);
  end;

begin
  JoinFor(FirstProperty);
  for Index := 0 to Query.Order.Orders().Count - 1 do
    JoinFor(Query.Order.Orders()[Index].PropertyName);
end;

function TOrmDao.Fetched(Join: THqlTable; Followed: Boolean): TObject;
var
  Index: Int;
  Value: TOrmValue;
  Column: TOrmColumn;
begin
  Result := nil;
  if not Db().Read(Join.Alias + '_' + Join.Plan.Key.Column, Join.Plan.Key.Prop.Kind, Value)
      or (OrmKeyText(Join.Plan.Key.Prop.Kind, Value) = '') then
    Exit;
  Result := Join.RelatedClass.NewObject();
  for Index := 0 to Join.Plan.Columns.Count - 1 do
  begin
    Column := Join.Plan.Columns[Index];
    if ReadColumn(Db(), Join.Alias + '_' + Column.Column, Column, Value) then
      OrmStore(Result, Column.Prop, Value);
  end;
  { a managed row receives the linked object the session manages }
  if Followed then
    Result := Adopt(Join.Plan, Result);
end;

function TOrmDao.FromOf(Query: TOrmQuery): string;
var
  Index: Int;
begin
  Result := ' from ' + Plan().Table;
  if not Query.Joined then
    Exit;
  Result := Result + ' t0';
  for Index := 1 to Query.Tables.Count - 1 do
    Result := Result + Query.Tables[Index].JoinSql;
end;

function TOrmDao.Condition(Target: TOrmTarget; Compare: TOrmCompare; Kind: TOrmKind; const Value: TOrmValue;
  IgnoreCase: Boolean; Bound: TList<TOrmBound>): string;
var
  Item: TOrmBound;
  Left, Right, Found: string;
begin
  if Compare = ocIsNull then
    Exit(Target.SqlName + ' is null');
  if Compare = ocIsNotNull then
    Exit(Target.SqlName + ' is not null');
  if Kind <> Target.Column.Prop.Kind then
    raise OrmFault('criterion-type', [Title(), Target.Column.Prop.Name, Target.TypeName]);
  if ((Compare = ocContains) or (Compare = ocStartsWith)) and (Kind <> okText) then
    raise OrmFault('text-only-compare', [Title(), Target.Column.Prop.Name, Target.TypeName]);
  Item := TOrmBound.Create();
  Item.Param := 'w' + IntToStr(Bound.Count);
  Item.What := Target.TypeName + '.' + Target.Column.Prop.Name;
  Item.Kind := StoredKind(Target.Column);
  Item.Value := StoredValue(Target.Column, Value);
  Bound.Add(Item);
  Left := Target.SqlName;
  Right := ':' + Item.Param;
  if IgnoreCase and (Kind = okText) then
  begin
    Left := 'lower(' + Left + ')';
    Right := 'lower(' + Right + ')';
  end;
  case Compare of
    ocEqual: Result := Left + ' = ' + Right;
    ocNotEqual: Result := Left + ' <> ' + Right;
    ocLess: Result := Left + ' < ' + Right;
    ocLessOrEqual: Result := Left + ' <= ' + Right;
    ocGreater: Result := Left + ' > ' + Right;
    ocGreaterOrEqual: Result := Left + ' >= ' + Right;
  else
    begin
      case Db().Dialect(Plan().Database) of
        odPostgres: Found := 'strpos(' + Left + ', ' + Right + ')';
        odMysql: Found := 'locate(' + Right + ', ' + Left + ')';
      else
        Found := 'instr(' + Left + ', ' + Right + ')';
      end;
      if Compare = ocContains then
        Result := Found + ' > 0'
      else
        Result := Found + ' = 1';
    end;
  end;
end;

{ ' where …' or ''. }
function TOrmDao.WhereOf(Query: TOrmQuery; Example: TOrmExample; Bound: TList<TOrmBound>): string;
var
  Index: Int;
  Column: TOrmColumn;
  Value: TOrmValue;
  Counts: Boolean;
  Compare: TOrmCompare;
  Parts: TList<String>;
  Criterion: TOrmCriterion;
  Group: TOrmExample;
  Alternatives: string;
  Inner: Int;
begin
  Result := '';
  if Example = nil then
  begin
    if Plan().Where <> '' then
      Result := ' where ' + OrmFilterSql(Plan(), Query.MainPrefix());
    Exit;
  end;
  Parts := TList<String>.Create();
  if Plan().Where <> '' then
    Parts.Add(OrmFilterSql(Plan(), Query.MainPrefix()));
  if Example.Sample() <> nil then
  begin
    NeedSameClass(Example.Sample(), 'FindFiltered');
    for Index := 0 to Example.Criteria().Count - 1 do
      TargetFor(Query, Example.Criteria()[Index].PropertyName, OrmFaultText('word-criterion', ['']), ouCriterion);
    if KeyOf(Example.Sample()) <> '' then
      { an example with the key searches for that row: the rest of the example does not count }
      Parts.Add(Condition(MainTarget(Query, Plan().Key), ocEqual, Plan().Key.Prop.Kind,
        OrmKeyValue(Plan().Key.Prop.Kind, KeyOf(Example.Sample())), False, Bound))
    else
      for Index := 0 to Plan().Columns.Count - 1 do
      begin
        Column := Plan().Columns[Index];
        if Example.IsExcluded(Column.Prop.Name) then
          Continue;
        Value := OrmLoad(Example.Sample(), Column.Prop);
        Compare := ocEqual;
        case Column.Prop.Kind of
          okInteger, okBoolean: Counts := Value.IntValue <> 0;
          okFloat: Counts := Value.FloatValue <> 0;
          okText:
            begin
              Counts := Value.Text <> '';
              if Example.IsContains() then
                Compare := ocContains
              else if Example.IsStartsWith() then
                Compare := ocStartsWith;
            end;
          okDate: Counts := Value.Date.Year <> 0;
          okDateTime: Counts := Value.DateTime.Date.Year <> 0;
        else
          Counts := False;
        end;
        { an enumeration at its first value says nothing, like a zero; and it is never "contains" }
        if (Column.Prop.Source <> nil) and (Column.Prop.Source.Kind = okEnum) then
        begin
          Counts := Column.Prop.Owner.Load(Example.Sample(), Column.Prop.Source).IntValue <> 0;
          Compare := ocEqual;
        end;
        if Counts then
          Parts.Add(Condition(MainTarget(Query, Column), Compare, Column.Prop.Kind, Value, Example.IsIgnoreCase(), Bound));
      end;
  end;
  for Index := 0 to Example.Criteria().Count - 1 do
  begin
    Criterion := Example.Criteria()[Index];
    Parts.Add(Condition(TargetFor(Query, Criterion.PropertyName, OrmFaultText('word-criterion', ['']), ouCriterion), Criterion.Compare, Criterion.Kind, Criterion.Value,
      Example.IsIgnoreCase(), Bound));
  end;
  for Index := 0 to Example.Groups().Count - 1 do
  begin
    Group := Example.Groups()[Index];
    if (Group.Sample() <> nil) or (Group.Orders().Count > 0) or (Group.Fetches().Count > 0) or (Group.Groups().Count > 0)
      or (Group.LeftJoins().Count > 0) then
      raise OrmFault('group-only-criteria', [Title()]);
    Alternatives := '';
    for Inner := 0 to Group.Criteria().Count - 1 do
    begin
      Criterion := Group.Criteria()[Inner];
      if Alternatives <> '' then
        Alternatives := Alternatives + ' or ';
      Alternatives := Alternatives + Condition(TargetFor(Query, Criterion.PropertyName, OrmFaultText('word-criterion', ['']), ouCriterion),
        Criterion.Compare, Criterion.Kind, Criterion.Value, Example.IsIgnoreCase() or Group.IsIgnoreCase(), Bound);
    end;
    if Alternatives <> '' then
      Parts.Add('(' + Alternatives + ')');
  end;
  for Index := 0 to Parts.Count - 1 do
    if Index = 0 then
      Result := ' where ' + Parts[Index]
    else
      Result := Result + ' and ' + Parts[Index];
end;

{ ' order by …': first the column asked for from outside (a table), then the order of the example
  or that of the DAO, the key last. }
function TOrmDao.OrderOf(Query: TOrmQuery; const FirstProperty: string; FirstDescending: Boolean): string;
var
  Index: Int;
  Seen: TList<String>;

  procedure Append(Found: TOrmTarget; Descending: Boolean);
  begin
    if Seen.IndexOf(Found.SqlName) >= 0 then
      Exit;
    Seen.Add(Found.SqlName);
    if Result <> '' then
      Result := Result + ', ';
    Result := Result + Found.SqlName;
    if Descending then
      Result := Result + ' desc';
  end;

begin
  Result := '';
  Seen := TList<String>.Create();
  if FirstProperty <> '' then
    Append(TargetFor(Query, FirstProperty, OrmFaultText('word-order', ['']), ouOrder), FirstDescending);
  for Index := 0 to Query.Order.Orders().Count - 1 do
    Append(TargetFor(Query, Query.Order.Orders()[Index].PropertyName, OrmFaultText('word-order', ['']), ouOrder),
      Query.Order.Orders()[Index].Descending);
  Append(MainTarget(Query, Plan().Key), False);
  Result := ' order by ' + Result;
end;

procedure TOrmDao.Search(Example: TOrmExample; const FirstProperty: string; FirstDescending: Boolean; Offset, Limit: Int64;
  Into: TList<TObject>; Followed: Boolean);
var
  Bound: TList<TOrmBound>;
  Index: Int;
  Sql, Selected, Conditions, Order: string;
  Query: TOrmQuery;
  Entity, Linked: TObject;
  Waiting: TOrmTracked;
  Join: THqlTable;
  OwnClass: TOrmClass;
  Inner: Int;
  Together: TList<String>;
begin
  Together := TList<String>.Create();
  { inside a transaction a query for managed objects must find what has just changed:
    it is written first. Outside it is not: writing happens only when asked (Flush) }
  if Followed and Db().InTransaction(Plan().Database) then
    Entities().Flush(Db(), Plan().Database);
  Bound := TList<TOrmBound>.Create();
  Query := QueryFor(Example, FirstProperty);
  { conditions and order first: they say which tables are joined }
  Conditions := WhereOf(Query, Example, Bound);
  Order := OrderOf(Query, FirstProperty, FirstDescending);
  { a fetched object by itself loses no row; a criterion or an order through the same link does, and it is one join }
  if Example <> nil then
    for Index := 0 to Example.Fetches().Count - 1 do
      JoinedTable(Query.Tables, Query.Tables[0], LinkFor(Example.Fetches()[Index], 'Fetch', False), True, Query.Aliases).Fetched := True;
  OwnClass := OrmClassNamed(Plan().TypeName);
  Selected := OrmSelectList(Plan(), '', '');
  if Query.Joined then
  begin
    Selected := OrmSelectList(Plan(), 't0.', '');
    for Index := 1 to Query.Tables.Count - 1 do
    begin
      Join := Query.Tables[Index];
      if Join.Fetched then
        Selected := Selected + ', ' + OrmSelectList(Join.Plan, Join.Alias + '.', Join.Alias + '_');
    end;
  end;
  Sql := 'select ' + Selected + FromOf(Query) + Conditions + Order;
  if Limit >= 0 then
    Sql := Sql + ' limit :row_limit offset :row_offset';
  try
    PrepareSql(Db(), Plan().Database, Sql);
    for Index := 0 to Bound.Count - 1 do
      BindValue(Bound[Index].Param, Bound[Index].Kind, Bound[Index].Value, Bound[Index].What);
    if Limit >= 0 then
    begin
      Db().ParamInteger('row_limit', Limit);
      Db().ParamInteger('row_offset', Offset);
    end;
    while not Db().EOF() do
    begin
      Entity := NewEntity();
      Fill(Entity);
      if Followed then
      begin
        Waiting := Entities().Find(Plan().TypeName, KeyOf(Entity));
        { a row waiting to be deleted is no longer found }
        if (Waiting <> nil) and Waiting.Removed then
        begin
          Db().Next();
          Continue;
        end;
        Entity := Adopt(Plan(), Entity);
        { the objects of one search stay together: Need loads a link for all of them at once }
        Waiting := Entities().Find(Plan().TypeName, KeyOf(Entity));
        Waiting.Batch := Together;
        Together.Add(Waiting.Key);
      end;
      for Index := 1 to Query.Tables.Count - 1 do
      begin
        Join := Query.Tables[Index];
        if not Join.Fetched then
          Continue;
        Linked := Fetched(Join, Followed);
        { an object the session already had may have changed its link since: it keeps what it has }
        if (Linked <> nil) and (OrmKeyOf(Entity, ColumnFor(Join.Link.By, Join.Link.Nested.Name))
          = OrmKeyOf(Linked, Join.Plan.Key)) then
          OwnClass.SetChild(Entity, Join.Link.Nested.LowerName, Linked);
      end;
      Into.Add(Entity);
      Db().Next();
    end;
  except
    on E: Exception do
    begin
      Db().Translate(E);
      raise;
    end;
  end;
end;

procedure TOrmDao.ReadComposed(const Sql: string; Bound: TList<TOrmBound>; Fetches: TList<THqlTable>; MayMiss: Boolean;
  Offset, Limit: Int64; Into: TList<TObject>);
var
  Index: Int;
  Entity, Linked, Owner: TObject;
  Read: TList<TObject>;
  Table: THqlTable;
  Value: TOrmValue;
  Waiting: TOrmTracked;
  Together: TList<String>;
  Whole: string;
begin
  Together := TList<String>.Create();
  { like Query: inside a transaction what has just changed is written first }
  if Db().InTransaction(Plan().Database) then
    Entities().Flush(Db(), Plan().Database);
  Whole := Sql;
  if Limit >= 0 then
    Whole := Whole + ' limit :row_limit offset :row_offset';
  try
    PrepareSql(Db(), Plan().Database, Whole);
    for Index := 0 to Bound.Count - 1 do
      BindValue(Bound[Index].Param, Bound[Index].Kind, Bound[Index].Value, Bound[Index].What);
    if Limit >= 0 then
    begin
      Db().ParamInteger('row_limit', Limit);
      Db().ParamInteger('row_offset', Offset);
    end;
    while not Db().EOF() do
    begin
      Entity := nil;
      { before a right join there can be no object at all }
      if not MayMiss or Db().Read(Plan().Key.Column, Plan().Key.Prop.Kind, Value) then
      begin
        Entity := NewEntity();
        Fill(Entity);
        Waiting := Entities().Find(Plan().TypeName, KeyOf(Entity));
        { a row waiting to be deleted is no longer found }
        if (Waiting <> nil) and Waiting.Removed then
        begin
          Db().Next();
          Continue;
        end;
        Entity := Adopt(Plan(), Entity);
        Waiting := Entities().Find(Plan().TypeName, KeyOf(Entity));
        { once, however many rows an object comes with: Need would fill its lists twice }
        if Waiting.Batch <> Together then
        begin
          Waiting.Batch := Together;
          Together.Add(Waiting.Key);
        end;
      end;
      { the linked objects of the fetched joins: each to its owner, the row or one read before }
      Read := TList<TObject>.Create();
      for Index := 0 to Fetches.Count - 1 do
      begin
        Table := Fetches[Index];
        Linked := ReadObject(Table, Table.Alias + '_');
        Read.Add(Linked);
        Owner := Entity;
        if Fetches.IndexOf(Table.Parent) >= 0 then
          Owner := Read[Fetches.IndexOf(Table.Parent)];
        { an object the session already had may have changed its link since: it keeps what it has }
        if (Owner <> nil) and (Linked <> nil) and (OrmKeyOf(Owner, Table.Parent.Plan.ColumnOf(Table.Link.By))
          = OrmKeyOf(Linked, Table.Plan.Key)) then
          OrmClassNamed(Table.Parent.Plan.TypeName).SetChild(Owner, Table.Link.Nested.LowerName, Linked);
      end;
      Into.Add(Entity);
      Db().Next();
    end;
  except
    on E: Exception do
    begin
      Db().Translate(E);
      raise;
    end;
  end;
end;

function TOrmDao.ReadObject(Table: THqlTable; const Prefix: string): TObject;
var
  Index: Int;
  Column: TOrmColumn;
  Value: TOrmValue;
begin
  Result := nil;
  if not Db().Read(Prefix + Table.Plan.Key.Column, Table.Plan.Key.Prop.Kind, Value)
      or (OrmKeyText(Table.Plan.Key.Prop.Kind, Value) = '') then
    Exit;
  { an object of the class of this DAO is made as this DAO makes them }
  if Table.Plan.TypeName = Plan().TypeName then
    Result := NewEntity()
  else
    Result := Table.RelatedClass.NewObject();
  for Index := 0 to Table.Plan.Columns.Count - 1 do
  begin
    Column := Table.Plan.Columns[Index];
    if ReadColumn(Db(), Prefix + Column.Column, Column, Value) then
      OrmStore(Result, Column.Prop, Value);
  end;
  Result := Adopt(Table.Plan, Result);
end;

function TOrmDao.CountComposed(const Sql: string; Bound: TList<TOrmBound>): Int64;
var
  Index: Int;
begin
  Result := 0;
  if Db().InTransaction(Plan().Database) then
    Entities().Flush(Db(), Plan().Database);
  try
    PrepareSql(Db(), Plan().Database, Sql);
    for Index := 0 to Bound.Count - 1 do
      BindValue(Bound[Index].Param, Bound[Index].Kind, Bound[Index].Value, Bound[Index].What);
    Result := Db().FieldInt('row_count');
  except
    on E: Exception do
    begin
      Db().Translate(E);
      raise;
    end;
  end;
end;

function TOrmDao.ExecuteComposed(const Sql: string; Bound: TList<TOrmBound>): Int;
var
  Index: Int;
  Pending: string;
begin
  Result := 0;
  if Db().InTransaction(Plan().Database) then
    Entities().Flush(Db(), Plan().Database);
  { outside a transaction nothing is written unless asked: what would be lost is said }
  Pending := Entities().PendingOn(Plan());
  if Pending <> '' then
    raise OrmFault('hql-change-pending', [Title(), Pending]);
  try
    PrepareSql(Db(), Plan().Database, Sql);
    for Index := 0 to Bound.Count - 1 do
      BindValue(Bound[Index].Param, Bound[Index].Kind, Bound[Index].Value, Bound[Index].What);
    Result := Db().Execute();
  except
    on E: Exception do
    begin
      Db().Translate(E);
      raise;
    end;
  end;
  Entities().ForgetTable(Plan());
end;

procedure TOrmDao.ReadValues(const Sql: string; Bound: TList<TOrmBound>; Columns: TList<THqlPiece>; Names: TList<String>;
  Offset, Limit: Int64; Into: TList<TOrmRow>);
var
  Index: Int;
  Whole: string;
  Row: TOrmRow;
  Cell: TOrmCount;
  Value: TOrmValue;
  Got, Dropped: Boolean;
  Table: THqlTable;
  Waiting: TOrmTracked;
  Together: TOrderedDictionary<string, TList<String>>;
  Keys: TList<String>;
begin
  { the objects of one class that come from this query: Need loads a link for all of them }
  Together := TOrderedDictionary<string, TList<String>>.Create();
  if Db().InTransaction(Plan().Database) then
    Entities().Flush(Db(), Plan().Database);
  Whole := Sql;
  if Limit >= 0 then
    Whole := Whole + ' limit :row_limit offset :row_offset';
  try
    PrepareSql(Db(), Plan().Database, Whole);
    for Index := 0 to Bound.Count - 1 do
      BindValue(Bound[Index].Param, Bound[Index].Kind, Bound[Index].Value, Bound[Index].What);
    if Limit >= 0 then
    begin
      Db().ParamInteger('row_limit', Limit);
      Db().ParamInteger('row_offset', Offset);
    end;
    while not Db().EOF() do
    begin
      Row := TOrmRow.Create(Names);
      Dropped := False;
      for Index := 0 to Columns.Count - 1 do
      begin
        Cell := TOrmCount.Create();
        Cell.Kind := Columns[Index].Kind;
        Cell.Count := 0;
        Cell.IsObject := False;
        Cell.Entity := nil;
        Table := Columns[Index].ObjectTable;
        if Table <> nil then
        begin
          Cell.IsObject := True;
          Cell.Entity := ReadObject(Table, 'col_' + IntToStr(Index) + '_');
          if Cell.Entity <> nil then
          begin
            Value := OrmLoad(Cell.Entity, Table.Plan.Key.Prop);
            Waiting := Entities().Find(Table.Plan.TypeName, OrmKeyText(Table.Plan.Key.Prop.Kind, Value));
            if Waiting.Removed then
            begin
              { a row waiting to be deleted is no longer found: what has to be there drops the whole row }
              Cell.Entity := nil;
              Dropped := Dropped or not Table.MayMiss;
            end
            else
            begin
              Cell.Value := Value;
              Keys := nil;
              if not Together.TryGetValue(Table.Plan.TypeName, Keys) then
              begin
                Keys := TList<String>.Create();
                Together[Table.Plan.TypeName] := Keys;
              end;
              if Waiting.Batch <> Keys then
              begin
                Waiting.Batch := Keys;
                Keys.Add(Waiting.Key);
              end;
            end;
          end;
          Cell.IsNull := Cell.Entity = nil;
          Row.Cells.Add(Cell);
          Continue;
        end;
        if Columns[Index].Column <> nil then
          Got := ReadColumn(Db(), 'col_' + IntToStr(Index), Columns[Index].Column, Value)
        else
          Got := Db().Read('col_' + IntToStr(Index), Columns[Index].Kind, Value);
        Cell.IsNull := not Got;
        if Got then
          Cell.Value := Value;
        Row.Cells.Add(Cell);
      end;
      if not Dropped then
        Into.Add(Row);
      Db().Next();
    end;
  except
    on E: Exception do
    begin
      Db().Translate(E);
      raise;
    end;
  end;
end;

constructor TOrmRow.Create(Names: TList<String>);
begin
  FNames := Names;
  Cells := TList<TOrmCount>.Create();
end;

function TOrmRow.Count: Int;
begin
  Result := Cells.Count;
end;

function TOrmRow.IndexOf(const Name: string): Int;
begin
  Result := FNames.IndexOf(LowerCase(Name));
  if (Result < 0) or (Name = '') then
    raise OrmFault('hql-row-name', [Name]);
end;

function TOrmRow.IsNull(Index: Int): Boolean;
begin
  Result := Cells[Index].IsNull;
end;

function TOrmRow.AsText(Index: Int): string;
begin
  Result := Cells[Index].Text();
end;

function TOrmRow.AsInteger(Index: Int): Int64;
begin
  Result := 0;
  if Cells[Index].IsNull then
    Exit;
  if Cells[Index].Kind = okFloat then
    Result := Trunc(Cells[Index].Value.FloatValue)
  else
    Result := Cells[Index].Value.IntValue;
end;

function TOrmRow.AsFloat(Index: Int): Float64;
begin
  Result := 0;
  if Cells[Index].IsNull then
    Exit;
  if Cells[Index].Kind = okFloat then
    Result := Cells[Index].Value.FloatValue
  else
    Result := Cells[Index].Value.IntValue * 1.0;
end;

function TOrmRow.AsBoolean(Index: Int): Boolean;
begin
  Result := not Cells[Index].IsNull and (Cells[Index].Value.IntValue <> 0);
end;

function TOrmRow.Value(Index: Int): TOrmValue;
begin
  Result := Cells[Index].Value;
end;

function TOrmRow.AsObject(Index: Int): TObject;
begin
  if not Cells[Index].IsObject then
    raise OrmFault('hql-row-object', [IntToStr(Index)]);
  Result := Cells[Index].Entity;
end;

function TOrmDao.CreateQueryFor(Statement: THqlStatement): TOrmHql;
begin
  Result := TOrmHql.Create(Self, Statement, Db().Dialect(Plan().Database));
  Result.Check();
end;

function TOrmDao.NamedQuery(const Name: string): TOrmHql;
var
  Found: Int;
begin
  Found := Plan().QueryNames.IndexOf(LowerCase(Name));
  if Found < 0 then
    raise OrmFault('no-named-query', [Title(), Plan().TypeName, Name]);
  Result := CreateQueryFor(Plan().Queries[Found]);
end;

function TOrmDao.CreateQuery(const Text: string): TOrmHql;
begin
  Result := CreateQueryFor(ParsedQuery(Text));
end;

{ ---- a query written as text ---- }

function TOrmBound.IsList: Boolean;
begin
  Result := (Integers <> nil) or (Texts <> nil);
end;

{ A condition that does not depend on the row. }
function Always(Holds: Boolean): string;
begin
  if Holds then
    Result := '1 = 1'
  else
    Result := '1 = 0';
end;

function THqlPiece.IsComposed: Boolean;
begin
  Result := not IsValue and (Column = nil);
end;

constructor TOrmHql.Create(Dao: TOrmDao; Statement: THqlStatement; Dialect: TOrmDialect);
begin
  FDao := Dao;
  FPlan := Dao.Plan();
  FTitle := Dao.Title();
  FStatement := Statement;
  FDialect := Dialect;
  FValues := TList<TOrmBound>.Create();
  FFirst := -1;
  FMax := -1;
  FChecking := False;
  FFilter := False;
end;

constructor TOrmHql.CreateToCheck(Plan: TOrmPlan; Statement: THqlStatement);
begin
  FDao := nil;
  FPlan := Plan;
  FTitle := Plan.TypeName;
  FStatement := Statement;
  FDialect := odSqlite;
  FValues := TList<TOrmBound>.Create();
  FFirst := -1;
  FMax := -1;
  FChecking := False;
  FFilter := False;
end;

function TOrmHql.Stop(const Fault: string; At: Int; const First, Second: string): EOrmMapping;
begin
  Result := OrmFault(Fault, [IntToStr(At + 1), First, Second]);
end;

function TOrmHql.KindWord(Kind: TOrmKind): string;
begin
  case Kind of
    okText: Result := OrmFaultText('hql-kind-text', ['']);
    okInteger: Result := OrmFaultText('hql-kind-integer', ['']);
    okFloat: Result := OrmFaultText('hql-kind-float', ['']);
    okBoolean: Result := OrmFaultText('hql-kind-boolean', ['']);
    okDate: Result := OrmFaultText('hql-kind-date', ['']);
    okTime: Result := OrmFaultText('hql-kind-time', ['']);
    okDateTime: Result := OrmFaultText('hql-kind-datetime', ['']);
    okInstant: Result := OrmFaultText('hql-kind-instant', ['']);
  else
    Result := OrmFaultText('hql-kind-other', ['']);
  end;
end;

{ The value given to a parameter (its name in lowercase), or nil. }
function TOrmHql.Given(const Name: string): TOrmBound;
var
  Index: Int;
begin
  Result := nil;
  for Index := 0 to FValues.Count - 1 do
    if FValues[Index].Param = Name then
      Result := FValues[Index];
end;

function TOrmHql.Put(const Name: string; Kind: TOrmKind; const Value: TOrmValue): TOrmHql;
var
  Item: TOrmBound;
  Lower: string;
begin
  Result := Self;
  Lower := LowerCase(Name);
  if FStatement.Params.IndexOf(Lower) < 0 then
    raise OrmFault('hql-param-unknown', [Name]);
  Item := Given(Lower);
  if Item = nil then
  begin
    Item := TOrmBound.Create();
    Item.Param := Lower;
    Item.What := ':' + Name;
    FValues.Add(Item);
  end;
  Item.Kind := Kind;
  Item.Value := Value;
  Item.IsNull := False;
  Item.Integers := nil;
  Item.Texts := nil;
end;

function TOrmHql.SetNull(const Name: string): TOrmHql;
begin
  Result := Put(Name, okOther, OrmInteger(0));
  Given(LowerCase(Name)).IsNull := True;
end;

function TOrmHql.SetIntegers(const Name: string; Values: TList<Int>): TOrmHql;
var
  Index: Int;
  Copied: TList<Int>;
begin
  Copied := TList<Int>.Create();
  for Index := 0 to Values.Count - 1 do
    Copied.Add(Values[Index]);
  Result := Put(Name, okInteger, OrmInteger(0));
  Given(LowerCase(Name)).Integers := Copied;
end;

function TOrmHql.SetTexts(const Name: string; Values: TList<String>): TOrmHql;
var
  Index: Int;
  Copied: TList<String>;
begin
  Copied := TList<String>.Create();
  for Index := 0 to Values.Count - 1 do
    Copied.Add(Values[Index]);
  Result := Put(Name, okText, OrmText(''));
  Given(LowerCase(Name)).Texts := Copied;
end;

function TOrmHql.SetText(const Name, Value: string): TOrmHql;
begin
  Result := Put(Name, okText, OrmText(Value));
end;

function TOrmHql.SetInteger(const Name: string; Value: Int64): TOrmHql;
begin
  Result := Put(Name, okInteger, OrmInteger(Value));
end;

function TOrmHql.SetFloat(const Name: string; Value: Float64): TOrmHql;
begin
  Result := Put(Name, okFloat, OrmFloat(Value));
end;

function TOrmHql.SetBoolean(const Name: string; Value: Boolean): TOrmHql;
begin
  Result := Put(Name, okBoolean, OrmBoolean(Value));
end;

function TOrmHql.SetDate(const Name: string; const Value: TDate): TOrmHql;
begin
  Result := Put(Name, okDate, OrmDate(Value));
end;

function TOrmHql.SetTime(const Name: string; const Value: TTime): TOrmHql;
begin
  Result := Put(Name, okTime, OrmTime(Value));
end;

function TOrmHql.SetDateTime(const Name: string; const Value: TDateTime): TOrmHql;
begin
  Result := Put(Name, okDateTime, OrmDateTime(Value));
end;

function TOrmHql.SetInstant(const Name: string; const Value: TInstant): TOrmHql;
begin
  Result := Put(Name, okInstant, OrmInstant(Value));
end;

function TOrmHql.SetFirst(Offset: Int64): TOrmHql;
begin
  Result := Self;
  NeedReading();
  if Offset < 0 then
    raise OrmFault('negative-range', [FTitle]);
  FFirst := Offset;
end;

function TOrmHql.SetMax(Limit: Int64): TOrmHql;
begin
  Result := Self;
  NeedReading();
  if Limit < 0 then
    raise OrmFault('negative-range', [FTitle]);
  FMax := Limit;
end;

function TOrmHql.TableFor(Parent: THqlTable; Link: TOrmLink; KeepRows: Boolean): THqlTable;
begin
  Result := JoinedTable(FTables, Parent, Link, KeepRows, FAliases);
end;

function TOrmHql.NewAlias: string;
begin
  Result := 't' + IntToStr(FAliases);
  FAliases := FAliases + 1;
end;

function TOrmHql.StartOf(Node: THqlNode; out Index: Int): THqlTable;
var
  Each, Scope: Int;
  First: string;
begin
  Result := nil;
  Index := 0;
  First := LowerCase(Node.Names[0]);
  for Each := 0 to FTables.Count - 1 do
    if (FTables[Each].Name <> '') and (FTables[Each].Name = First) then
    begin
      Result := FTables[Each];
      Index := 1;
    end;
  if Index = 1 then
    Exit;
  { in a subquery: an alias of a query around it, the nearest first }
  for Scope := FOuter.Count - 1 downto 0 do
  begin
    for Each := 0 to FOuter[Scope].Count - 1 do
      if (FOuter[Scope][Each].Name <> '') and (FOuter[Scope][Each].Name = First) then
      begin
        Result := FOuter[Scope][Each];
        Index := 1;
      end;
    if Index = 1 then
      Exit;
  end;
  { no alias: the class that has the property, here or in a query around }
  Result := Exposing(FTables, Node);
  Scope := FOuter.Count - 1;
  while (Result = nil) and (Scope >= 0) do
  begin
    Result := Exposing(FOuter[Scope], Node);
    Scope := Scope - 1;
  end;
  { nobody has it: whoever looks for it in the class of the query will say so (where the root of a
    subquery is being looked for, that of the query around) }
  if (Result = nil) and (FTables.Count > 0) then
    Result := FTables[0]
  else if Result = nil then
    Result := FOuter[FOuter.Count - 1][0];
end;

function TOrmHql.Exposing(Tables: TList<THqlTable>; Node: THqlNode): THqlTable;
var
  Index: Int;
  Name, Owners: string;
  Alone: Boolean;
  Found: Int;

  function Has(Table: THqlTable): Boolean;
  begin
    Result := (Table.Plan.ColumnOf(Name) <> nil) or (Table.Plan.LinkOf(Name) <> nil) or (LowerCase(Name) = 'id');
  end;

begin
  Result := nil;
  if Tables.Count = 0 then
    Exit;
  Name := Node.Names[0];
  Alone := True;
  for Index := 1 to Tables.Count - 1 do
    Alone := Alone and not Tables[Index].Independent;
  { one class and its links: what the class has is its own, whatever the joined ones have }
  if Alone and Has(Tables[0]) then
    Exit(Tables[0]);
  Found := 0;
  Owners := '';
  for Index := 0 to Tables.Count - 1 do
    if Tables[Index].Declared and Has(Tables[Index]) then
    begin
      Found := Found + 1;
      if Found = 1 then
        Result := Tables[Index]
      else
        Owners := Owners + ', ';
      Owners := Owners + Tables[Index].Plan.TypeName;
    end;
  if Found > 1 then
    raise OrmFault('hql-ambiguous', [IntToStr(Node.Position + 1), Name, Owners]);
end;

function TOrmHql.ClassTable(const Name: string; At: Int): THqlTable;
begin
  Result := THqlTable.Create();
  Result.RelatedClass := OrmClassNamed(Name);
  if Result.RelatedClass = nil then
    raise Stop('hql-unknown-class', At, Name, '');
  Result.Plan := OrmPlanOf(Result.RelatedClass.NewObject());
  if Result.Plan = nil then
    raise Stop('hql-class-no-table', At, Name, '');
  if LowerCase(Result.Plan.Database) <> LowerCase(FPlan.Database) then
    raise Stop('hql-class-database', At, Name, FPlan.TypeName);
  Result.Parent := nil;
  Result.Link := nil;
  Result.Path := '';
  Result.Independent := True;
end;

function TOrmHql.NamesClass(Join: THqlJoin): Boolean;
var
  Index: Int;
  Name: string;
begin
  if Join.IsCross or Join.IsRoot then
    Exit(True);
  if Join.Path.Names.Count <> 1 then
    Exit(False);
  Name := LowerCase(Join.Path.Names[0]);
  for Index := 0 to FTables.Count - 1 do
    if (FTables[Index].Name <> '') and (FTables[Index].Name = Name) then
      Exit(False);
  { a link written with no alias comes before a class with the same name, as in HQL }
  if Exposing(FTables, Join.Path) <> nil then
    Exit(False);
  Result := OrmClassNamed(Join.Path.Names[0]) <> nil;
end;

function TOrmHql.ObjectOf(Node: THqlNode; KeepRows: Boolean): THqlTable;
var
  Index, Step: Int;
  Start: THqlTable;
  Current, Related: TOrmPlan;
  Link: TOrmLink;
  RelatedClass: TOrmClass;
begin
  Result := nil;
  if FFilter or (Node.Kind <> hnPath) then
    Exit;
  Start := StartOf(Node, Index);
  if FTables.IndexOf(Start) < 0 then
    Exit;
  { where it leads, before joining anything }
  Current := Start.Plan;
  for Step := Index to Node.Names.Count - 1 do
  begin
    if (Current.ColumnOf(Node.Names[Step]) <> nil) or (LowerCase(Node.Names[Step]) = 'id') then
      Exit;
    Link := Current.LinkOf(Node.Names[Step]);
    if (Link = nil) or Link.IsList then
      Exit;
    Related := RelatedPlan(Current, Link, RelatedClass);
    if LowerCase(Related.Database) <> LowerCase(FPlan.Database) then
      raise Stop('hql-class-database', Node.Position, Related.TypeName, FPlan.TypeName);
    Current := Related;
  end;
  Result := Start;
  for Step := Index to Node.Names.Count - 1 do
    Result := TableFor(Result, Result.Plan.LinkOf(Node.Names[Step]), KeepRows and (Step = Node.Names.Count - 1));
end;

procedure TOrmHql.OnlyJoin(Node: THqlNode);
var
  Before: Int;
begin
  if Node.Kind = hnNull then
    Exit;
  Before := FBound.Count;
  if ObjectOf(Node, False) = nil then
    ValueOf(Node);
  while FBound.Count > Before do
    FBound.Delete(FBound.Count - 1);
end;

function TOrmHql.ObjectPiece(Table: THqlTable; At: Int): THqlPiece;
begin
  Result := THqlPiece.Create();
  Result.Position := At;
  Result.IsValue := False;
  Result.Kind := Table.Plan.Key.Prop.Kind;
  Result.Column := Table.Plan.Key;
  Result.Sql := Table.Alias + '.' + Table.Plan.Key.Column;
  Result.ObjectTable := Table;
  Result.KeyName := '';
end;

function TOrmHql.SortedOf(Node: THqlNode): THqlPiece;
var
  Table: THqlTable;
begin
  { by the key: who has no such object has a place in the order too }
  Table := ObjectOf(Node, True);
  if Table <> nil then
    Result := ObjectPiece(Table, Node.Position)
  else
    Result := ValueOf(Node);
end;

function TOrmHql.GroupingOf(Groups: TList<THqlNode>): string;
var
  Index, Inner: Int;
  Table: THqlTable;
  Piece: THqlPiece;

  procedure Add(const Sql: string);
  begin
    if Result <> '' then
      Result := Result + ', ';
    Result := Result + Sql;
  end;

begin
  Result := '';
  for Index := 0 to Groups.Count - 1 do
  begin
    { those with no such object are a group too, unless it is selected, or one of its properties is named }
    Table := ObjectOf(Groups[Index], True);
    if Table <> nil then
    begin
      { all its columns: not every database knows that the others follow from the key. What is computed is an
        expression of these, and can be selected }
      Table.Grouped := True;
      for Inner := 0 to Table.Plan.Columns.Count - 1 do
        if Table.Plan.Columns[Inner].Formula = '' then
          Add(Table.Alias + '.' + Table.Plan.Columns[Inner].Column);
      Continue;
    end;
    Piece := ValueOf(Groups[Index]);
    if Piece.IsValue then
      raise Stop('hql-type', Piece.Position, '«group by»', KindWord(Piece.Kind));
    Add(Piece.Sql);
  end;
  if Result <> '' then
    Result := ' group by ' + Result;
end;

function TOrmHql.LinkKeySql(Owner: THqlTable; Link: TOrmLink; Related: TOrmPlan): string;
var
  Path: string;
  Found: THqlTable;
  Scope: Int;

  procedure Look(Tables: TList<THqlTable>);
  var
    Index: Int;
  begin
    for Index := 0 to Tables.Count - 1 do
      if Tables[Index].Grouped and (Tables[Index].Path = Path) then
        Found := Tables[Index];
  end;

begin
  { grouped by the linked object, its key is among what the rows are grouped by, the column of the link is not }
  Path := Owner.Alias + '.' + Link.Nested.LowerName;
  Found := nil;
  Look(FTables);
  for Scope := 0 to FOuter.Count - 1 do
    Look(FOuter[Scope]);
  if Found <> nil then
    Result := Found.Alias + '.' + Related.Key.Column
  else
    Result := Owner.Alias + '.' + Owner.Plan.ColumnOf(Link.By).Column;
end;

{ True if Name is in the text as a whole name, whatever the case. }
function MentionsName(const Sql, Name: string): Boolean;
var
  Where, Wanted: string;
  Start, Position, Finish: Int;
begin
  Result := False;
  Where := LowerCase(Sql);
  Wanted := LowerCase(Name);
  Start := 0;
  Position := Pos(Wanted, Where);
  while Position >= 0 do
  begin
    Position := Start + Position;
    Finish := Position + Length(Wanted);
    if ((Position = 0) or not IsNameByte(Where[Position - 1])) and ((Finish >= Length(Where)) or not IsNameByte(Where[Finish])) then
      Exit(True);
    Start := Position + 1;
    Position := Pos(Wanted, Copy(Where, Start, Length(Where) - Start));
  end;
end;

{ count, sum and the like, not inside a subquery. }
function HasAggregate(Node: THqlNode): Boolean;
var
  Index: Int;
begin
  Result := Node.Kind = hnAggregate;
  for Index := 0 to Node.Children.Count - 1 do
    Result := Result or HasAggregate(Node.Children[Index]);
end;

function TOrmHql.SubqueryOf(Sub: THqlStatement; At: Int; Place: THqlPlace; Count: Int; Columns: TList<THqlPiece>): string;
var
  Asked: THqlReading;

  { Every query put together selects as many values as are wanted. }
  procedure NeedValues(Each: THqlStatement);
  var
    Index: Int;
  begin
    for Index := 0 to Each.Members.Count - 1 do
      NeedValues(Each.Members[Index]);
    if (Each.Members.Count > 0) or (Each.Selected.Count = Count) then
      Exit;
    if Count = 1 then
      raise Stop('hql-sub-one', At, '', '');
    raise Stop('hql-sub-many', At, IntToStr(Count), IntToStr(Each.Selected.Count));
  end;

  function IsCut(Each: THqlStatement): Boolean;
  var
    Index: Int;
  begin
    Result := (Each.Limit <> nil) or (Each.Offset <> nil);
    for Index := 0 to Each.Members.Count - 1 do
      Result := Result or IsCut(Each.Members[Index]);
  end;

begin
  if FFilter then
    raise OrmFault('hql-sub-filter', []);
  Asked := hrExists;
  if Place <> hlExists then
  begin
    Asked := hrKeys;
    NeedValues(Sub);
  end;
  Result := '(' + SelectOf(Sub, Asked, Place = hlNamed, nil, Columns) + ')';
  { MySQL and MariaDB refuse a limit in a query after "in", "all" and "any", but not one further inside }
  if (Place = hlRows) and (FDialect = odMysql) and IsCut(Sub) then
    Result := Derived(Result);
end;

{ A query between parentheses as a value: it is compared like a column of that type. }
function TOrmHql.SubqueryPiece(Node: THqlNode; Place: THqlPlace): THqlPiece;
var
  Columns: TList<THqlPiece>;
  What: string;
begin
  Result := THqlPiece.Create();
  Result.Position := Node.Position;
  Result.IsValue := False;
  if Node.Sub = nil then
  begin
    { all(elements(a.Books)): the keys of the items of a list }
    if FFilter then
      raise OrmFault('hql-sub-filter', []);
    What := '{key}';
    if Place = hlNamed then
      What := What + ' as col_0';
    Result.Sql := ItemsOf(Node.Children[0], What);
    Result.Kind := FItemPlan.Key.Prop.Kind;
    Result.Column := FItemPlan.Key;
    Result.EntityName := FItemPlan.TypeName;
    Result.EntityTable := FItemPlan.Table;
    Exit;
  end;
  Columns := TList<THqlPiece>.Create();
  Result.Sql := SubqueryOf(Node.Sub, Node.Position, Place, 1, Columns);
  Result.Kind := Columns[0].Kind;
  Result.Column := Columns[0].Column;
  Result.EntityName := Columns[0].EntityName;
  Result.EntityTable := Columns[0].EntityTable;
end;

function TOrmHql.Derived(const Sql: string): string;
var
  Scope, Index: Int;

  procedure Look(Table: THqlTable);
  begin
    { MariaDB does not let a derived table name the query around it, and it is not told from MySQL here }
    if (FDialect = odMysql) and MentionsName(Sql, Table.Alias) then
      raise OrmFault('hql-sub-limit', [Table.Plan.TypeName]);
  end;

begin
  for Index := 0 to FTables.Count - 1 do
    Look(FTables[Index]);
  for Scope := 0 to FOuter.Count - 1 do
    for Index := 0 to FOuter[Scope].Count - 1 do
      Look(FOuter[Scope][Index]);
  Result := '(select * from ' + Sql + ' ' + NewAlias() + ')';
end;

{ Called with no table yet: the path belongs to the query around. }
procedure TOrmHql.LinkedRoot(Path: THqlNode; Main: THqlTable; out Middle, Condition: string);
var
  Start: THqlTable;
  Current, Related: TOrmPlan;
  RelatedClass: TOrmClass;
  Link: TOrmLink;
  Step, First: Int;
  Owner: THqlNode;
  OwnerKey: string;
begin
  Start := StartOf(Path, First);
  Current := Start.Plan;
  Related := nil;
  Link := nil;
  for Step := First to Path.Names.Count - 1 do
  begin
    Link := Current.LinkOf(Path.Names[Step]);
    if Link = nil then
    begin
      if Current.ColumnOf(Path.Names[Step]) <> nil then
        raise Stop('hql-join-value', Path.Position, Path.Names[Step], '');
      raise Stop('hql-no-property', Path.Position, Current.TypeName, Path.Names[Step]);
    end;
    if Link.IsList and (Step < Path.Names.Count - 1) then
      raise Stop('hql-through-list', Path.Position, Path.Names[Step], '');
    Related := RelatedPlan(Current, Link, RelatedClass);
    if Step < Path.Names.Count - 1 then
      Current := Related;
  end;
  Main.Plan := Related;
  Main.RelatedClass := RelatedClass;
  { the key of who has the link; for a linked object, its own }
  Owner := THqlNode.Create(hnPath, Path.Position);
  for Step := 0 to Path.Names.Count - 1 do
    if not Link.IsList or (Step < Path.Names.Count - 1) then
      Owner.Names.Add(Path.Names[Step]);
  OwnerKey := ' = ' + OperandOf(Owner).Sql;
  Middle := '';
  if not Link.IsList then
    Condition := Main.Alias + '.' + Related.Key.Column + OwnerKey
  else if Link.Through = '' then
    Condition := Main.Alias + '.' + Related.ColumnOf(Link.By).Column + OwnerKey
  else
  begin
    Middle := Link.Through + ' ' + Main.Alias + 'j';
    Condition := Main.Alias + 'j.' + Link.OwnColumn + OwnerKey;
    Main.JoinSql := ' join ' + Related.Table + ' ' + Main.Alias + ' on ' + Main.Alias + '.' + Related.Key.Column + ' = ' + Main.Alias + 'j.'
      + Link.OtherColumn;
  end;
end;

{ Its tables are its own; the aliases of the queries around it can be named in its conditions. }
function TOrmHql.SelectOf(Sub: THqlStatement; Asked: THqlReading; Named: Boolean; Wanted, Columns: TList<THqlPiece>): string;
var
  Kept: TList<THqlTable>;
  KeptNoAggregates, KeptShare, KeptMatch, WithNames: Boolean;
  KeptPrints, KeptFilters: TList<String>;
  Main, Table: THqlTable;
  Reading: THqlReading;
  Index, Items: Int;
  Conditions, Grouping, Chosen, Text, Middle, Condition, Order: string;
  Groups: TList<THqlNode>;
  Piece: THqlPiece;
begin
  if Sub.Members.Count > 0 then
  begin
    if Asked = hrExists then
      Exit(SetOf(Sub, hrKeys, Wanted, Columns));
    Exit(SetOf(Sub, Asked, Wanted, Columns));
  end;
  Reading := Asked;
  { what is ordered, or counted once, and then cut, depends on what is selected }
  if (Asked = hrExists) and ((Sub.Orders.Count > 0) or (Sub.Distinct and (Sub.Offset <> nil))) then
    Reading := hrKeys;
  Main := THqlTable.Create();
  Main.Name := Sub.Alias;
  Main.Path := '';
  Main.Parent := nil;
  Main.Link := nil;
  Main.JoinSql := '';
  Main.Fetched := False;
  Main.Declared := True;
  if Sub.SourcePath = nil then
  begin
    Main.RelatedClass := OrmClassNamed(Sub.EntityName);
    if Main.RelatedClass = nil then
      raise Stop('hql-unknown-class', Sub.ClassPosition, Sub.EntityName, '');
    Main.Plan := OrmPlanOf(Main.RelatedClass.NewObject());
    if Main.Plan = nil then
      raise Stop('hql-sub-no-table', Sub.ClassPosition, Sub.EntityName, '');
  end;
  Kept := FTables;
  KeptNoAggregates := FNoAggregates;
  KeptShare := FShare;
  KeptMatch := FMatchGroups;
  KeptPrints := FGroupPrints;
  FGroupPrints := nil;
  KeptFilters := FMainFilters;
  FMainFilters := TList<String>.Create();
  FOuter.Add(Kept);
  FTables := TList<THqlTable>.Create();
  try
    Main.Alias := NewAlias();
    Middle := '';
    FNoAggregates := True;
    if Sub.SourcePath <> nil then
    begin
      LinkedRoot(Sub.SourcePath, Main, Middle, Condition);
      FMainFilters.Add(Condition);
    end;
    { the first: what the path of the root went through comes after it }
    FTables.Insert(0, Main);
    if LowerCase(Main.Plan.Database) <> LowerCase(FPlan.Database) then
      raise Stop('hql-sub-database', Sub.ClassPosition, Main.Plan.TypeName, '');
    if Main.Plan.Where <> '' then
      FMainFilters.Add(OrmFilterSql(Main.Plan, Main.Alias + '.'));
    for Index := 0 to Sub.Joins.Count - 1 do
    begin
      if Sub.Joins[Index].Fetch then
        raise Stop('hql-set-fetch', Sub.Joins[Index].Position, '', '');
      JoinOf(Sub.Joins[Index]);
    end;
    Conditions := '';
    for Index := 0 to FMainFilters.Count - 1 do
    begin
      if Index > 0 then
        Conditions := Conditions + ' and ';
      Conditions := Conditions + FMainFilters[Index];
    end;
    if Sub.Where <> nil then
    begin
      if Conditions <> '' then
        Conditions := Conditions + ' and ';
      Conditions := Conditions + '(' + ConditionOf(Sub.Where) + ')';
    end;
    if Conditions <> '' then
      Conditions := ' where ' + Conditions;
    FNoAggregates := False;
    if (Sub.Groups.Count > 0) or ((Wanted <> nil) and Sub.Distinct) then
      FShare := FDialect <> odMysql;
    Groups := GroupsOf(Sub);
    Grouping := GroupingOf(Groups);
    KeepGroups(Groups);
    if Sub.Having <> nil then
      Grouping := Grouping + ' having ' + ConditionOf(Sub.Having);
    { a limit orders by what is selected, which needs a name for it }
    WithNames := Named or ((Sub.Orders.Count > 0) and ((Sub.Limit <> nil) or (Sub.Offset <> nil)));
    if Reading = hrExists then
    begin
      Chosen := '1';
      { what is selected is not read, but the objects it goes through have to be there }
      for Index := 0 to Sub.Selected.Count - 1 do
        OnlyJoin(Sub.Selected[Index].Value);
    end
    else
    begin
      Chosen := '';
      Items := Sub.Selected.Count;
      if Items = 0 then
        Items := 1;
      for Index := 0 to Items - 1 do
      begin
        Table := nil;
        if Sub.Selected.Count = 0 then
          Table := Main
        else if Reading = hrWhole then
          Table := ObjectOf(Sub.Selected[Index].Value, False);
        if Table <> nil then
        begin
          Piece := ObjectPiece(Table, Sub.ClassPosition);
          if Sub.Selected.Count > 0 then
            Piece.Position := Sub.Selected[Index].Value.Position;
        end
        else if Reading = hrWhole then
          Piece := ValueOf(Sub.Selected[Index].Value)
        else
          Piece := OperandOf(Sub.Selected[Index].Value);
        if (Table <> nil) and (Reading = hrWhole) then
        begin
          Piece.KeyName := 'col_' + IntToStr(Index) + '_' + Table.Plan.Key.Column;
          Text := OrmSelectList(Table.Plan, Table.Alias + '.', 'col_' + IntToStr(Index) + '_');
        end
        else
        begin
          if Table <> nil then
          begin
            Piece.ObjectTable := nil;
            Piece.EntityName := Table.Plan.TypeName;
            Piece.EntityTable := Table.Plan.Table;
          end;
          if Wanted = nil then
            Text := Written(Piece, nil)
          else
            Text := AsWanted(Piece, Wanted[Index]);
          if WithNames then
            Text := Text + ' as col_' + IntToStr(Index);
        end;
        if Index > 0 then
          Chosen := Chosen + ', ';
        Chosen := Chosen + Text;
        Columns.Add(Piece);
      end;
      if Sub.Distinct then
        Chosen := 'distinct ' + Chosen;
    end;
    Order := OrderInside(Sub, Columns, WithNames) + LimitInside(Sub);
    Result := 'select ' + Chosen + ' from ';
    if Middle <> '' then
      Result := Result + Middle
    else
      Result := Result + Main.Plan.Table + ' ' + Main.Alias;
    for Index := 0 to FTables.Count - 1 do
      Result := Result + FTables[Index].JoinSql;
    Result := Result + Conditions + Grouping + Order;
  finally
    FTables := Kept;
    FMainFilters := KeptFilters;
    FOuter.Delete(FOuter.Count - 1);
    FNoAggregates := KeptNoAggregates;
    FShare := KeptShare;
    FMatchGroups := KeptMatch;
    FGroupPrints := KeptPrints;
  end;
end;

function TOrmHql.GroupsOf(Sub: THqlStatement): TList<THqlNode>;
var
  Index: Int;
  Group: THqlNode;
begin
  Result := TList<THqlNode>.Create();
  for Index := 0 to Sub.Groups.Count - 1 do
  begin
    Group := Sub.Groups[Index];
    if Group.Kind = hnInteger then
    begin
      if (Group.IntValue < 1) or (Group.IntValue > Sub.Selected.Count) or HasAggregate(Sub.Selected[Int(Group.IntValue) - 1].Value) then
        raise Stop('hql-group-position', Group.Position, IntToStr(Group.IntValue), '');
      Group := Sub.Selected[Int(Group.IntValue) - 1].Value;
    end;
    Result.Add(Group);
  end;
end;

function TOrmHql.SelectedAt(Sub: THqlStatement; Sorted: THqlNode; Columns: TList<THqlPiece>): Int;
var
  Index, Last: Int;
  Print: string;
begin
  Result := -1;
  { a name given with "as" in the select can order the rows }
  if (Sorted.Kind = hnPath) and (Sorted.Names.Count = 1) then
    for Index := Sub.Selected.Count - 1 downto 0 do
      if Sub.Selected[Index].Name = LowerCase(Sorted.Names[0]) then
        Result := Index;
  { a whole number is the position, from 1, of what is selected (with no "select", of the object) }
  if Sorted.Kind = hnInteger then
  begin
    Last := Sub.Selected.Count;
    if Last = 0 then
      Last := 1;
    if (Sorted.IntValue < 1) or (Sorted.IntValue > Last) then
      raise Stop('hql-order-position', Sorted.Position, IntToStr(Sorted.IntValue), '');
    Exit(Int(Sorted.IntValue) - 1);
  end;
  { what is selected, written again with its values: the same column (with "distinct" it has to be) }
  if (Result < 0) and (Sorted.Kind <> hnPath) and not Sorted.IsCondition() and HasValues(Sorted) then
  begin
    Print := PrintOf(Sorted);
    for Index := 0 to Sub.Selected.Count - 1 do
      if (Result < 0) and not Sub.Selected[Index].Value.IsCondition() and (PrintOf(Sub.Selected[Index].Value) = Print)
          and not Columns[Index].IsValue then
        Result := Index;
  end;
end;

{ The order of a query inside another. With no limit it changes nothing (and some databases refuse it in some
  places): it is looked at, and not written. }
function TOrmHql.OrderInside(Sub: THqlStatement; Columns: TList<THqlPiece>; Named: Boolean): string;
var
  Index, Chosen, Before: Int;
  One, Again: string;
  Sorted: THqlNode;
  Piece: THqlPiece;
  OnNulls: Boolean;
begin
  Result := '';
  Before := FBound.Count;
  for Index := 0 to Sub.Orders.Count - 1 do
  begin
    Sorted := Sub.Orders[Index].Value;
    OnNulls := (FDialect = odMysql) and (Sub.Orders[Index].Nulls <> hoNullsAsDatabase);
    Chosen := SelectedAt(Sub, Sorted, Columns);
    if Chosen >= 0 then
    begin
      One := 'col_' + IntToStr(Chosen);
      if Columns[Chosen].KeyName <> '' then
        One := Columns[Chosen].KeyName;
      Again := One;
      { as in Translated: no name of a count inside an expression, on MariaDB }
      if OnNulls and (Columns[Chosen].KeyName = '') and (Sub.Selected.Count > 0)
          and ((Sub.Groups.Count > 0) or HasAggregate(Sub.Selected[Chosen].Value)) then
        Again := Written(OperandOf(Sub.Selected[Chosen].Value), nil);
    end
    else
    begin
      Piece := SortedOf(Sorted);
      if Piece.IsValue then
        raise Stop('hql-type', Piece.Position, '«order by»', KindWord(Piece.Kind));
      One := Piece.Sql;
      Again := One;
      if OnNulls then
        Again := SortedOf(Sorted).Sql;
    end;
    if Index > 0 then
      Result := Result + ', ';
    Result := Result + OrderedBy(Sub.Orders[Index], One, Again);
  end;
  if (Sub.Limit = nil) and (Sub.Offset = nil) then
  begin
    while FBound.Count > Before do
      FBound.Delete(FBound.Count - 1);
    Exit('');
  end;
  if Result <> '' then
    Result := ' order by ' + Result;
end;

function TOrmHql.LimitInside(Sub: THqlStatement): string;
var
  Limit, Offset: Int64;
  KeptShare: Boolean;
begin
  if FChecking or ((Sub.Limit = nil) and (Sub.Offset = nil)) then
    Exit('');
  Limit := RowNumberOf(Sub.Limit, -1, 'limit');
  Offset := RowNumberOf(Sub.Offset, -1, 'offset');
  { as in RowsWanted }
  if Limit < 0 then
    Limit := 4611686018427387904;
  KeptShare := FShare;
  FShare := False;
  Result := ' limit ' + BoundAs(okInteger, OrmInteger(Limit), '');
  if Offset > 0 then
    Result := Result + ' offset ' + BoundAs(okInteger, OrmInteger(Offset), '');
  FShare := KeptShare;
end;

{ ---- union, intersect, except ---- }

function PairOf(NodeKind: THqlNodeKind; Left, Right: THqlNode): THqlNode;
begin
  Result := THqlNode.Create(NodeKind, Left.Position);
  Result.Children.Add(Left);
  Result.Children.Add(Right);
end;

{ The first of the queries put together: it gives the names. }
function FirstOf(Sub: THqlStatement): THqlStatement;
begin
  Result := Sub;
  while Result.Members.Count > 0 do
    Result := Result.Members[0];
end;

function TOrmHql.AsWanted(Piece, Common: THqlPiece): string;
var
  Kind: TOrmKind;
  TypeName: string;
begin
  if not Piece.IsValue then
  begin
    Result := Piece.Sql;
    { Booleans kept in different ways become numbers }
    if (Common.Kind = okBoolean) and (Piece.Column <> nil) and (Piece.Column.TrueText <> '')
        and ((Common.Column = nil) or (Common.Column.TrueText = '')) then
      Result := 'case when ' + Result + ' is null then null when ' + Result + ' = ' + BoundAs(okText, OrmText(Piece.Column.TrueText), '')
        + ' then 1 else 0 end';
    Exit;
  end;
  Result := Written(Piece, Common);
  if IsOpen(Piece) then
    Exit;
  { a value has the type of the column it is in, and the database must be told: PostgreSQL looks at two queries
    at a time, and MySQL at what is beside a parameter }
  Kind := Common.Kind;
  if (Common.Column <> nil) and (Common.Column.TrueText <> '') then
    Kind := okText;
  if FDialect = odPostgres then
  begin
    case Kind of
      okInteger, okBoolean: TypeName := 'bigint';
      okFloat: TypeName := 'double precision';
      okDate: TypeName := 'date';
      okTime: TypeName := 'time';
      okDateTime: TypeName := 'timestamp';
      okInstant: TypeName := 'timestamp with time zone';
    else
      TypeName := 'text';
    end;
    Exit('cast(' + Result + ' as ' + TypeName + ')');
  end;
  if (FDialect <> odMysql) or Piece.IsNull then
    Exit;
  case Kind of
    okText: Result := 'concat(' + Result + ')';
    okInteger, okBoolean: Result := 'cast(' + Result + ' as signed)';
    okFloat: Result := '(' + Result + ' + 0e0)';
    okDate: Result := 'cast(concat(' + Result + ') as date)';
    okTime: Result := 'cast(concat(' + Result + ') as time(6))';
    okDateTime, okInstant: Result := 'cast(concat(' + Result + ') as datetime(6))';
  end;
end;

{ What the columns of several queries have in common: as many, and each of one type, or objects of one class. }
function TOrmHql.SetCommon(Found: TList<TList<THqlPiece>>; Members: TList<THqlStatement>): TList<THqlPiece>;
var
  Column, Index, At: Int;
  Pieces: TList<THqlPiece>;
  First, Piece, Reference, Common: THqlPiece;
  Source: THqlStatement;

  function Called(One: THqlPiece): string;
  begin
    if One.ObjectTable <> nil then
      Result := One.ObjectTable.Plan.TypeName
    else
      Result := KindWord(One.Kind);
  end;

begin
  Result := TList<THqlPiece>.Create();
  for Index := 1 to Found.Count - 1 do
    if Found[Index].Count <> Found[0].Count then
    begin
      Source := FirstOf(Members[Index]);
      At := Source.ClassPosition;
      if Source.Selected.Count > 0 then
        At := Source.Selected[0].Value.Position;
      raise OrmFault('hql-set-size', [IntToStr(At + 1), IntToStr(Found[0].Count), IntToStr(Found[Index].Count)]);
    end;
  for Column := 0 to Found[0].Count - 1 do
  begin
    First := Found[0][Column];
    Pieces := TList<THqlPiece>.Create();
    Reference := nil;
    for Index := 0 to Found.Count - 1 do
    begin
      Piece := Found[Index][Column];
      if ((Piece.ObjectTable = nil) <> (First.ObjectTable = nil)) or ((Piece.ObjectTable <> nil)
          and (Piece.ObjectTable.Plan.TypeName <> First.ObjectTable.Plan.TypeName)) then
        raise Stop('hql-type', Piece.Position, Called(First), Called(Piece));
      if (Piece.EntityTable <> '') and (Reference = nil) then
        Reference := Piece
      else if Piece.EntityTable <> '' then
        NeedTogether(Reference, Piece);
      Pieces.Add(Piece);
    end;
    if First.ObjectTable <> nil then
    begin
      Result.Add(First);
      Continue;
    end;
    Common := CommonOf(Pieces);
    Common.Position := First.Position;
    if Reference <> nil then
    begin
      Common.EntityName := Reference.EntityName;
      Common.EntityTable := Reference.EntityTable;
    end;
    Result.Add(Common);
  end;
end;

{ The column that orders queries put together: there is nothing else to name. It is called as in the first of
  them: by its name or its position, or by the property selected; for an object, by its properties. }
function TOrmHql.SetOrderName(Sub: THqlStatement; Node: THqlNode; Columns: TList<THqlPiece>): string;
var
  First: THqlStatement;
  Index, Found: Int;
  Whole, Path, Rest: string;
  Column: TOrmColumn;

  function Dotted(Names: TList<String>): string;
  var
    Step: Int;
  begin
    Result := '';
    for Step := 0 to Names.Count - 1 do
    begin
      if Step > 0 then
        Result := Result + '.';
      Result := Result + LowerCase(Names[Step]);
    end;
  end;

  function NameAt(Which: Int): string;
  begin
    Result := 'col_' + IntToStr(Which);
    if Columns[Which].ObjectTable <> nil then
      Result := Columns[Which].KeyName;
  end;

begin
  First := FirstOf(Sub);
  if Node.Kind = hnInteger then
  begin
    if (Node.IntValue < 1) or (Node.IntValue > Columns.Count) then
      raise Stop('hql-order-position', Node.Position, IntToStr(Node.IntValue), '');
    Exit(NameAt(Int(Node.IntValue) - 1));
  end;
  Whole := '';
  if Node.Kind = hnPath then
  begin
    Whole := Dotted(Node.Names);
    for Index := 0 to First.Selected.Count - 1 do
      if First.Selected[Index].Name = Whole then
        Exit(NameAt(Index));
    { b.Title; or Title, if one only is called so }
    Found := -1;
    for Index := 0 to First.Selected.Count - 1 do
      if First.Selected[Index].Value.Kind = hnPath then
      begin
        Path := Dotted(First.Selected[Index].Value.Names);
        if Path = Whole then
          Exit(NameAt(Index));
        if (Node.Names.Count = 1) and (Columns[Index].ObjectTable = nil)
            and (LowerCase(First.Selected[Index].Value.Names[First.Selected[Index].Value.Names.Count - 1]) = Whole) then
          if Found < 0 then
            Found := Index
          else
            Found := Columns.Count;
      end;
    if (Found >= 0) and (Found < Columns.Count) then
      Exit(NameAt(Found));
    { a property of an object }
    for Index := 0 to Columns.Count - 1 do
      if (Found < 0) and (Columns[Index].ObjectTable <> nil) then
      begin
        Path := First.Alias;
        if First.Selected.Count > 0 then
          Path := Dotted(First.Selected[Index].Value.Names);
        if (Whole = Path) and (Path <> '') then
          Exit(NameAt(Index));
        Rest := '';
        if (Path <> '') and (Copy(Whole, 0, Length(Path) + 1) = Path + '.') then
          Rest := Copy(Whole, Length(Path) + 1, Length(Whole) - Length(Path) - 1)
        else if (Node.Names.Count = 1) and (Columns.Count = 1) then
          Rest := Whole;
        if (Rest = '') or (Pos('.', Rest) >= 0) then
          Continue;
        Column := Columns[Index].ObjectTable.Plan.ColumnOf(Rest);
        if (Column = nil) and (Rest = 'id') then
          Column := Columns[Index].ObjectTable.Plan.Key;
        if Column <> nil then
          Exit('col_' + IntToStr(Index) + '_' + Column.Column);
      end;
  end;
  raise Stop('hql-set-order', Node.Position, '', '');
end;

{ Around: the order needs the queries to be inside another one. }
function TOrmHql.SetOrder(Sub: THqlStatement; Columns: TList<THqlPiece>; out Around: Boolean): string;
var
  Index: Int;
  Name: string;
begin
  Result := '';
  Around := False;
  for Index := 0 to Sub.Orders.Count - 1 do
  begin
    Name := SetOrderName(Sub, Sub.Orders[Index].Value, Columns);
    if Index > 0 then
      Result := Result + ', ';
    Result := Result + OrderedBy(Sub.Orders[Index], Name, Name);
    { MySQL: "x is null" is an expression, and a "union" is ordered by its columns }
    Around := Around or ((FDialect = odMysql) and (Sub.Orders[Index].Nulls <> hoNullsAsDatabase));
  end;
end;

function TOrmHql.SetOf(Sub: THqlStatement; Asked: THqlReading; Wanted, Columns: TList<THqlPiece>): string;
var
  Found: TList<TList<THqlPiece>>;
  Commons, Own: TList<THqlPiece>;
  Member: THqlStatement;
  Index, Column, Before, Aliases, KeptScope: Int;
  Text, Order: string;
  Around: Boolean;
begin
  Commons := Wanted;
  KeptScope := FShareScope;
  if Commons = nil then
  begin
    { once to know what the columns are, and once to write them as they have to be together }
    Before := FBound.Count;
    Aliases := FAliases;
    Found := TList<TList<THqlPiece>>.Create();
    for Index := 0 to Sub.Members.Count - 1 do
    begin
      Own := TList<THqlPiece>.Create();
      SelectOf(Sub.Members[Index], Asked, True, nil, Own);
      Found.Add(Own);
    end;
    Commons := SetCommon(Found, Sub.Members);
    while FBound.Count > Before do
      FBound.Delete(FBound.Count - 1);
    FAliases := Aliases;
  end;
  Result := '';
  for Index := 0 to Sub.Members.Count - 1 do
  begin
    Member := Sub.Members[Index];
    Own := TList<THqlPiece>.Create();
    { a value is not one parameter with that of another query, where it can be of another type }
    FShareScope := FAliases;
    Text := SelectOf(Member, Asked, True, Commons, Own);
    if (Member.Members.Count > 0) or (Member.Orders.Count > 0) or (Member.Limit <> nil) or (Member.Offset <> nil) then
      if FDialect = odSqlite then
        { it has no parentheses for a query }
        Text := 'select * from (' + Text + ') ' + NewAlias()
      else
        Text := '(' + Text + ')';
    if Index > 0 then
      Result := Result + ' ' + Sub.Operators[Index - 1] + ' ';
    Result := Result + Text;
    for Column := 0 to Own.Count - 1 do
      if Own[Column].ObjectTable = nil then
      begin
        if Index = 0 then
          Columns.Add(Commons[Column]);
      end
      else if Index = 0 then
        Columns.Add(Own[Column])
      else
        { an object can be missing if it can be in one of them }
        Columns[Column].ObjectTable.MayMiss := Columns[Column].ObjectTable.MayMiss or Own[Column].ObjectTable.MayMiss;
  end;
  FShareScope := KeptScope;
  { the whole text: who reads it cuts it (RowsWanted), and puts its order }
  if Sub = FStatement then
    Exit;
  Order := SetOrder(Sub, Columns, Around);
  if (Sub.Limit = nil) and (Sub.Offset = nil) then
    Exit;
  if Around then
  begin
    { without the parentheses Derived puts around it }
    Result := Derived('(' + Result + ')');
    Result := Copy(Result, 1, Length(Result) - 2);
  end;
  if Order <> '' then
    Result := Result + ' order by ' + Order;
  Result := Result + LimitInside(Sub);
end;

function TOrmHql.SetTranslated(Counting: Boolean): string;
var
  First: THqlStatement;
  Index: Int;
  Order: string;
  Around, Objects: Boolean;
begin
  StartMain();
  { each query has its own tables }
  FTables := TList<THqlTable>.Create();
  FMainFilters := TList<String>.Create();
  FListFetches := TList<String>.Create();
  FFetchConditions := '';
  Result := SetOf(FStatement, hrWhole, nil, FColumns);
  First := FirstOf(FStatement);
  Objects := False;
  for Index := 0 to FColumns.Count - 1 do
  begin
    Objects := Objects or (FColumns[Index].ObjectTable <> nil);
    if First.Selected.Count > 0 then
      FNames.Add(First.Selected[Index].Name)
    else
      FNames.Add('');
  end;
  if Counting and not Objects then
    raise OrmFault('hql-count-grouped', [FTitle]);
  if Counting then
    Exit('select count(*) as row_count from (' + Result + ') counted');
  Order := SetOrder(FStatement, FColumns, Around);
  if Around then
    Result := 'select * from (' + Result + ') ' + NewAlias();
  { the key last, as for every query that gives objects }
  if GivesOneObject() then
  begin
    if Order <> '' then
      Order := Order + ', ';
    Order := Order + FColumns[0].KeyName;
  end;
  if Order <> '' then
    Result := Result + ' order by ' + Order;
end;

{ ---- several values together ---- }

{ (a, b) = (c, d), <>, <, <=, >, >=, is [not] distinct from: written as what it means, so that each value is
  compared as it would be alone; with a subquery at one side, as the databases have it. }
function TOrmHql.TupleCondition(Node: THqlNode): string;
var
  Left, Right, Mirror: THqlNode;
  Index: Int;
  Strict: string;

  function Compared(Which: Int; const Sign: string): THqlNode;
  begin
    Result := THqlNode.Create(Node.Kind, Node.Position);
    Result.Text := Sign;
    Result.Negated := Node.Negated;
    Result.Children.Add(Left.Children[Which]);
    Result.Children.Add(Right.Children[Which]);
  end;

begin
  Left := Node.Children[0];
  Right := Node.Children[1];
  if (Left.Kind <> hnTuple) and (Left.Kind = hnSubquery) and (Node.Kind = hnCompare) then
  begin
    { the tuple at the left }
    Mirror := THqlNode.Create(hnCompare, Node.Position);
    Mirror.Text := Node.Text;
    if Copy(Node.Text, 0, 1) = '>' then
      Mirror.Text := '<' + Copy(Node.Text, 1, 1)
    else if (Copy(Node.Text, 0, 1) = '<') and (Node.Text <> '<>') then
      Mirror.Text := '>' + Copy(Node.Text, 1, 1);
    Mirror.Children.Add(Right);
    Mirror.Children.Add(Left);
    Exit(TupleCondition(Mirror));
  end;
  if (Left.Kind = hnTuple) and (Node.Kind = hnCompare) then
  begin
    if Right.Kind = hnSubquery then
      Exit(TupleRows(Left, Right.Sub, Node.Text, hlValue));
    if (Right.Kind = hnQuantified) and (Right.Sub <> nil) and (Node.Text = '=') and (Right.Text = 'any') then
      Exit(TupleRows(Left, Right.Sub, 'in', hlRows));
    if (Right.Kind = hnQuantified) and (Right.Sub <> nil) and (Node.Text = '<>') and (Right.Text = 'all') then
      Exit(TupleRows(Left, Right.Sub, 'not in', hlRows));
  end;
  if (Left.Kind <> hnTuple) or (Right.Kind <> hnTuple) then
    raise Stop('hql-tuple-place', Node.Position, '', '');
  if Left.Children.Count <> Right.Children.Count then
    raise Stop('hql-tuple-size', Right.Position, IntToStr(Left.Children.Count), IntToStr(Right.Children.Count));
  Index := Left.Children.Count - 1;
  Mirror := Compared(Index, Node.Text);
  Strict := Copy(Node.Text, 0, 1);
  for Index := Left.Children.Count - 2 downto 0 do
    if Node.Kind = hnDistinctFrom then
    begin
      if Node.Negated then
        Mirror := PairOf(hnAnd, Compared(Index, ''), Mirror)
      else
        Mirror := PairOf(hnOr, Compared(Index, ''), Mirror);
    end
    else if Node.Text = '=' then
      Mirror := PairOf(hnAnd, Compared(Index, '='), Mirror)
    else if Node.Text = '<>' then
      Mirror := PairOf(hnOr, Compared(Index, '<>'), Mirror)
    else
      { the first that differ decide }
      Mirror := PairOf(hnOr, Compared(Index, Strict), PairOf(hnAnd, Compared(Index, '='), Mirror));
  Result := ConditionOf(Mirror);
end;

function TOrmHql.TupleIn(Node: THqlNode): string;
var
  Whole, One: THqlNode;
  Index: Int;
  Word: string;
begin
  if (Node.Children.Count = 2) and (Node.Children[1].Kind = hnSubquery) then
  begin
    Word := 'in';
    if Node.Negated then
      Word := 'not in';
    Exit(TupleRows(Node.Children[0], Node.Children[1].Sub, Word, hlRows));
  end;
  Whole := nil;
  for Index := 1 to Node.Children.Count - 1 do
  begin
    One := THqlNode.Create(hnCompare, Node.Position);
    One.Text := '=';
    One.Children.Add(Node.Children[0]);
    One.Children.Add(Node.Children[Index]);
    if Node.Children[Index].Kind <> hnTuple then
      raise Stop('hql-tuple-place', Node.Children[Index].Position, '', '');
    if Whole = nil then
      Whole := One
    else
    begin
      One.Position := Node.Position;
      Whole := PairOf(hnOr, Whole, One);
    end;
  end;
  if Whole = nil then
    Exit(Always(Node.Negated));
  if Node.Negated then
  begin
    One := THqlNode.Create(hnNot, Node.Position);
    One.Children.Add(Whole);
    Whole := One;
  end;
  Result := ConditionOf(Whole);
end;

{ Several values and the rows of a query that selects as many. }
function TOrmHql.TupleRows(Tuple: THqlNode; Sub: THqlStatement; const Word: string; Place: THqlPlace): string;
var
  Columns: TList<THqlPiece>;
  Index: Int;
  Piece: THqlPiece;
  Rows: string;
begin
  Columns := TList<THqlPiece>.Create();
  Rows := SubqueryOf(Sub, Tuple.Position, Place, Tuple.Children.Count, Columns);
  Result := '(';
  for Index := 0 to Tuple.Children.Count - 1 do
  begin
    if Index > 0 then
      Result := Result + ', ';
    Piece := OperandOf(Tuple.Children[Index]);
    NeedTogether(Piece, Columns[Index]);
    Result := Result + Written(Piece, Columns[Index]);
  end;
  Result := Result + ') ' + Word + ' ' + Rows;
end;

{ KeepSteps, KeepOwner: whether the rows stay when one of the objects gone through, or the last one (the owner of
  the link), is not there. }
procedure TOrmHql.LinkAt(Node: THqlNode; KeepSteps, KeepOwner: Boolean; out Owner: THqlTable; out Link: TOrmLink);
var
  Index: Int;
begin
  Owner := StartOf(Node, Index);
  if Index >= Node.Names.Count then
    raise Stop('hql-join-value', Node.Position, Node.Names[0], '');
  while True do
  begin
    Link := Owner.Plan.LinkOf(Node.Names[Index]);
    if Link = nil then
    begin
      if Owner.Plan.ColumnOf(Node.Names[Index]) <> nil then
        raise Stop('hql-join-value', Node.Position, Node.Names[Index], '');
      raise Stop('hql-no-property', Node.Position, Owner.Plan.TypeName, Node.Names[Index]);
    end;
    if Index = Node.Names.Count - 1 then
      Exit;
    if Link.IsList then
      raise Stop('hql-through-list', Node.Position, Node.Names[Index], '');
    Owner := TableFor(Owner, Link, KeepSteps or (KeepOwner and (Index = Node.Names.Count - 2)));
    Index := Index + 1;
  end;
end;

function TOrmHql.ItemsOf(Node: THqlNode; const What: string): string;
begin
  Result := ItemsWith(Node, What, nil);
end;

{ A value or a path as an operand of a comparison: there an object stands for its key. }
function TOrmHql.OperandOf(Node: THqlNode): THqlPiece;
begin
  FEntityAsKey := Node.Kind = hnPath;
  try
    Result := ValueOf(Node);
  finally
    FEntityAsKey := False;
  end;
end;

(* The items of a list as a subquery; with Member only the item that is that object. What: what is selected,
   where {key} is the key of an item. *)
function TOrmHql.ItemsWith(Node: THqlNode; const What: string; Member: THqlPiece): string;
var
  Owner: THqlTable;
  Link: TOrmLink;
  Related: TOrmPlan;
  RelatedClass: TOrmClass;
  Item: THqlPiece;
  Only, OwnerKey: string;
  Through: TOrmLink;
  Index: Int;

  { " and <the key of the item> = <the member>", or nothing }
  function Is_(const KeySql: string): string;
  begin
    Result := '';
    if Member <> nil then
      Result := ' and ' + KeySql + ' = ' + Only;
  end;

begin
  if Node.Kind <> hnPath then
    raise Stop('hql-not-list', Node.Position, '', '');
  Through := nil;
  if AtTopOfChange() then
  begin
    { the list of a linked object, in an "update" or a "delete": the key of its owner is read on its own }
    StartOf(Node, Index);
    if Node.Names.Count - Index > 1 then
      Through := FPlan.LinkOf(Node.Names[Index]);
    if (Through <> nil) and Through.IsList then
      Through := nil;
  end;
  if Through <> nil then
  begin
    LinkAt(EnterLink(Node, Index, Through), False, True, Owner, Link);
    { "in" and not "=": MariaDB turns an "exists" with equalities into an "in", and there has no place for a query }
    OwnerKey := ' in ' + LeaveLink(Through, Owner.Alias + '.' + Owner.Plan.Key.Column, Node.Names.Count - Index > 2);
  end
  else
  begin
    { an owner that is not there has no items, and its row stays: only its key is looked at }
    LinkAt(Node, False, True, Owner, Link);
    OwnerKey := ' = ' + Owner.Alias + '.' + Owner.Plan.Key.Column;
  end;
  if not Link.IsList then
    raise Stop('hql-not-list', Node.Position, Link.Nested.Name, '');
  Related := RelatedPlan(Owner.Plan, Link, RelatedClass);
  FItemPlan := Related;
  Only := '';
  if Member <> nil then
  begin
    Item := THqlPiece.Create();
    Item.Position := Node.Position;
    Item.IsValue := False;
    Item.Kind := Related.Key.Prop.Kind;
    Item.Column := Related.Key;
    Item.EntityName := Related.TypeName;
    Item.EntityTable := Related.Table;
    NeedTogether(Item, Member);
    Only := Written(Member, Item);
  end;
  if (Link.Through <> '') and (Related.Where = '') then
    Exit('(select ' + Replaced(What, '{key}', 'e.' + Link.OtherColumn) + ' from ' + Link.Through + ' e where e.' + Link.OwnColumn + OwnerKey
      + Is_('e.' + Link.OtherColumn) + ')');
  { the items the class of the list does not see are not items }
  if Link.Through <> '' then
    Exit('(select ' + Replaced(What, '{key}', 'ei.' + Related.Key.Column) + ' from ' + Link.Through + ' e join ' + Related.Table + ' ei on ei.' + Related.Key.Column + ' = e.'
      + Link.OtherColumn + ' where e.' + Link.OwnColumn + OwnerKey
      + OrmAndFilter(Related, 'ei.') + Is_('ei.' + Related.Key.Column) + ')');
  Result := '(select ' + Replaced(What, '{key}', 'e.' + Related.Key.Column) + ' from ' + Related.Table + ' e where e.' + Related.ColumnOf(Link.By).Column + OwnerKey
    + OrmAndFilter(Related, 'e.') + Is_('e.' + Related.Key.Column) + ')';
end;

{ A join written in the query: a linked object, the items of a list (one row per item), a class. }
procedure TOrmHql.JoinOf(Join: THqlJoin);
var
  Owner, Table: THqlTable;
  Link: TOrmLink;
  Index: Int;
  Middle, MiddleOn, Linked, Path: string;
  OfClass: Boolean;
begin
  OfClass := NamesClass(Join);
  if not OfClass then
    { the objects gone through are joined in the way of the join they lead to, as in Hibernate }
    LinkAt(Join.Path, Join.IsRight or not Join.Inner, False, Owner, Link);
  if Join.Alias <> '' then
    for Index := 0 to FTables.Count - 1 do
      if FTables[Index].Name = Join.Alias then
        raise Stop('hql-alias-twice', Join.AliasPosition, Join.Alias, '');
  if Join.Fetch and Join.IsRight then
    raise Stop('hql-fetch-right', Join.Position, '', '');
  if OfClass then
  begin
    if Join.Fetch then
      raise Stop('hql-fetch-parent', Join.Path.Position, '', '');
    Table := ClassTable(Join.Path.Names[0], Join.Path.Position);
    Table.Name := Join.Alias;
    Table.Alias := NewAlias();
    Table.IsRoot := Join.IsRoot;
    Table.Many := True;
    if Join.IsCross or Join.IsRoot then
      { "cross join" and the comma bind in a way of their own on each database: a join whose condition always
        holds is the same on all }
      AddJoin(Table, Join, '', '', Always(True))
    else
    begin
      if Join.Extra = nil then
        raise Stop('hql-join-on', Join.Path.Position, Join.Path.Names[0], '');
      AddJoin(Table, Join, '', '', '');
    end;
    Exit;
  end;
  if Join.Fetch and Link.IsList then
  begin
    { a list is not read with the rows: one row per item would give the object several times and
      cut the pages in the middle of a list. It is read right after, once for all the objects
      found (as Need does); "join" without "left" keeps only who has items }
    if (Owner <> FTables[0]) or (Join.Extra <> nil) then
      raise Stop('hql-fetch-list', Join.Path.Position, Link.Nested.Name, '');
    if FListFetches.IndexOf(Link.Nested.LowerName) < 0 then
      FListFetches.Add(Link.Nested.LowerName);
    if Join.Inner then
    begin
      if FFetchConditions <> '' then
        FFetchConditions := FFetchConditions + ' and ';
      FFetchConditions := FFetchConditions + 'exists ' + ItemsOf(Join.Path, '1');
    end;
    Exit;
  end;
  if Join.Fetch then
  begin
    { a condition would leave empty a link that is there, and the object is the session's: whoever
      reads it later would see it with no linked object }
    if Join.Extra <> nil then
      raise Stop('hql-fetch-with', Join.Path.Position, Link.Nested.Name, '');
    if (Owner <> FTables[0]) and not Owner.Fetched then
      raise Stop('hql-fetch-parent', Join.Path.Position, '', '');
  end;
  Table := THqlTable.Create();
  Table.Name := Join.Alias;
  Table.Alias := NewAlias();
  Table.Plan := RelatedPlan(Owner.Plan, Link, Table.RelatedClass);
  Table.Parent := Owner;
  Table.Link := Link;
  Table.Fetched := Join.Fetch;
  { after a right join there can be rows with nothing of the class of the query, each with its own }
  Table.Many := Link.IsList or Owner.Many or Join.IsRight;
  Table.Path := '';
  Middle := '';
  MiddleOn := '';
  if not Link.IsList then
  begin
    { a path with dots through the same link finds this table, if it is an inner join, the first for that link; a
      left join only where the path has to lose no row, and if it holds just what the link leads to: with a
      condition it has nothing where the condition fails. A right join has objects that no link leads to }
    Path := Owner.Alias + '.' + Link.Nested.LowerName;
    if not Join.IsRight and (Join.Inner or (Join.Extra = nil)) then
      Table.Path := Path;
    for Index := 0 to FTables.Count - 1 do
      if (FTables[Index].Path = Path) and (not Join.Inner or not FTables[Index].IsLeft) then
        Table.Path := '';
    Linked := Table.Alias + '.' + Table.Plan.Key.Column + ' = ' + Owner.Alias + '.' + Owner.Plan.ColumnOf(Link.By).Column;
  end
  else if Link.Through = '' then
    Linked := Table.Alias + '.' + Table.Plan.ColumnOf(Link.By).Column + ' = ' + Owner.Alias + '.' + Owner.Plan.Key.Column
  else
  begin
    Middle := Link.Through + ' ' + Table.Alias + 'j';
    MiddleOn := Table.Alias + 'j.' + Link.OwnColumn + ' = ' + Owner.Alias + '.' + Owner.Plan.Key.Column;
    Linked := Table.Alias + '.' + Table.Plan.Key.Column + ' = ' + Table.Alias + 'j.' + Link.OtherColumn;
  end;
  AddJoin(Table, Join, Middle, MiddleOn, Linked);
end;

{ The SQL of a join: Middle and MiddleOn are the table in the middle of a many-to-many link and its
  condition ('' for the others), Linked is the condition of the link ('' if there is no link). The fixed
  filter of the class is a condition more. }
procedure TOrmHql.AddJoin(Table: THqlTable; Join: THqlJoin; const Middle, MiddleOn, Linked: string);
var
  Index, Before, Place: Int;
  Word, Condition, Own, Inside, Joined: string;
  Passed: THqlTable;

  function ComesFromIt(Reached: THqlTable): Boolean;
  var
    Each: THqlTable;
  begin
    Each := Reached;
    while (Each <> nil) and (Each <> Table) do
      Each := Each.Parent;
    Result := Each = Table;
  end;

  procedure Add(const Sql: string);
  begin
    if Sql = '' then
      Exit;
    if Condition <> '' then
      Condition := Condition + ' and ';
    Condition := Condition + Sql;
  end;

begin
  Condition := '';
  Inside := '';
  Own := OrmFilterSql(Table.Plan, Table.Alias + '.');
  Word := ' join ';
  Table.Declared := True;
  Table.MayMiss := False;
  Table.IsLeft := not Join.Inner;
  if Join.IsRight then
  begin
    Word := ' right join ';
    { the rows of this table stay even with nothing before them. In the "where" the filters of what is before
      would drop them: they decide what there is to go with. Its own filter is there instead, because
      here it would only leave the row with nothing before it }
    for Index := 0 to FTables.Count - 1 do
    begin
      if FTables[Index].IsRoot then
        raise Stop('hql-right-root', Join.Position, '', '');
      FTables[Index].MayMiss := True;
    end;
    for Index := 0 to FMainFilters.Count - 1 do
      Add(FMainFilters[Index]);
    FMainFilters.Clear();
    if Own <> '' then
      FMainFilters.Add(Own);
  end
  else
    Add(Own);
  if not Join.Inner then
  begin
    Word := ' left join ';
    Table.MayMiss := True;
  end;
  FTables.Add(Table);
  if Join.Extra <> nil then
  begin
    Before := FTables.Count;
    Add('(' + ConditionOf(Join.Extra) + ')');
    { the objects the condition goes through are joined before it can name them: those reached from what was
      there already before this table, those reached from this table together with it, between parentheses. They
      are inner joins, as everywhere: a row that lacks the first ones is lost even if this is a left join, an item
      that lacks the second ones is not joined. Hibernate does the same }
    Place := FTables.IndexOf(Table);
    for Index := Before to FTables.Count - 1 do
    begin
      Passed := FTables[Index];
      if ComesFromIt(Passed) then
      begin
        Inside := Inside + Passed.JoinSql;
        Passed.JoinSql := '';
      end
      else
      begin
        FTables.Delete(Index);
        FTables.Insert(Place, Passed);
        Place := Place + 1;
      end;
    end;
  end;
  Joined := Table.Plan.Table + ' ' + Table.Alias;
  if Inside <> '' then
    Joined := '(' + Joined + Inside + ')';
  Table.JoinSql := Joined + ' on ' + Linked;
  if (Middle <> '') and not Join.Inner and (Condition <> '') then
  begin
    { the row in the middle and the item go together or not at all: joined one after the other, a row whose
      item does not satisfy the condition would stay, with no item }
    Table.JoinSql := ' left join (' + Middle + ' join ' + Table.JoinSql + ') on ' + MiddleOn + ' and ' + Condition;
    Exit;
  end;
  if (Linked <> '') and (Condition <> '') then
    Condition := ' and ' + Condition;
  Table.JoinSql := Word + Table.JoinSql + Condition;
  if Middle <> '' then
  begin
    Word := ' join ';
    if not Join.Inner then
      Word := ' left join ';
    Table.JoinSql := Word + Middle + ' on ' + MiddleOn + Table.JoinSql;
  end;
end;

function TOrmHql.Fetches: TList<THqlTable>;
var
  Index: Int;
begin
  Result := TList<THqlTable>.Create();
  for Index := 0 to FTables.Count - 1 do
    if FTables[Index].Fetched then
      Result.Add(FTables[Index]);
end;

{ b.Title, Title, b.Author.Name, b.Author.Country.Name, b.id, b.Author.id. }
function TOrmHql.PathOf(Node: THqlNode): THqlPiece;
var
  Index: Int;
  Current: THqlTable;
  Name: string;
  Column, KeyColumn: TOrmColumn;
  Link: TOrmLink;
  Related: TOrmPlan;
  RelatedClass: TOrmClass;
  Rest: THqlNode;
  AsKey: Boolean;
begin
  Result := THqlPiece.Create();
  Result.Position := Node.Position;
  Result.IsValue := False;
  AsKey := FEntityAsKey;
  FEntityAsKey := False;
  Current := StartOf(Node, Index);
  { current_date and its sisters, unless the class has a property called so }
  if (Index = 0) and (Node.Names.Count = 1) and (Current.Plan.ColumnOf(Node.Names[0]) = nil) and (Current.Plan.LinkOf(Node.Names[0]) = nil) then
  begin
    Result := NowOf(LowerCase(Node.Names[0]), Node.Position);
    if Result <> nil then
      Exit;
    Result := THqlPiece.Create();
    Result.Position := Node.Position;
    Result.IsValue := False;
  end;
  if Index >= Node.Names.Count then
  begin
    if not AsKey then
      raise Stop('hql-entity-path', Node.Position, Node.Names[0], '');
    { an object where a comparison wants a value: its key }
    Result.Sql := OrmColumnSql(Current.Plan.Key, Current.Alias + '.');
    Result.Kind := Current.Plan.Key.Prop.Kind;
    Result.Column := Current.Plan.Key;
    Result.EntityName := Current.Plan.TypeName;
    Result.EntityTable := Current.Plan.Table;
    Exit;
  end;
  while True do
  begin
    Name := Node.Names[Index];
    Column := NamedColumn(Current.Plan, Name);
    if Column <> nil then
    begin
      if Index < Node.Names.Count - 1 then
        raise Stop('hql-no-property', Node.Position, Current.Plan.TypeName + '.' + Column.Prop.Name, Node.Names[Index + 1]);
      Result.Sql := OrmColumnSql(Column, Current.Alias + '.');
      Result.Kind := Column.Prop.Kind;
      Result.Column := Column;
      Exit;
    end;
    Link := Current.Plan.LinkOf(Name);
    if Link = nil then
      raise Stop('hql-no-property', Node.Position, Current.Plan.TypeName, Name);
    if Link.IsList then
      raise Stop('hql-through-list', Node.Position, Name, '');
    if Index = Node.Names.Count - 1 then
    begin
      if not AsKey then
        raise Stop('hql-entity-path', Node.Position, Name, '');
      { the linked object, compared by its key: the column of the link, no join }
      Related := RelatedPlan(Current.Plan, Link, RelatedClass);
      Result.Sql := LinkKeySql(Current, Link, Related);
      Result.Kind := Related.Key.Prop.Kind;
      Result.Column := Related.Key;
      Result.EntityName := Related.TypeName;
      Result.EntityTable := Related.Table;
      Exit;
    end;
    if Index = Node.Names.Count - 2 then
    begin
      { the key of the linked object is the column of the link: no join }
      Related := RelatedPlan(Current.Plan, Link, RelatedClass);
      KeyColumn := NamedColumn(Related, Node.Names[Index + 1]);
      if KeyColumn = Related.Key then
      begin
        Result.Sql := LinkKeySql(Current, Link, Related);
        Result.Kind := Related.Key.Prop.Kind;
        Result.Column := Related.Key;
        Exit;
      end;
    end;
    if AtTopOfChange() then
    begin
      Rest := EnterLink(Node, Index, Link);
      FEntityAsKey := AsKey;
      Result := PathOf(Rest);
      Result.Sql := LeaveLink(Link, Result.Sql, True);
      Exit;
    end;
    Current := TableFor(Current, Link, False);
    Index := Index + 1;
  end;
end;

function TOrmHql.IsNumber(Piece: THqlPiece): Boolean;
begin
  { okOther: NULL, or what comes from a parameter that has no value yet }
  Result := (Piece.Kind = okInteger) or (Piece.Kind = okFloat) or (Piece.Kind = okOther);
end;

{ A value bound to the statement: the name of its parameter, with the colon. Name: of the parameter of
  the query it comes from ('' for a value written in the text). }
function TOrmHql.BoundAs(Kind: TOrmKind; const Value: TOrmValue; const Name: string): string;
var
  Item: TOrmBound;
  Index: Int;
  Origin: string;
begin
  Origin := '';
  if FShare then
  begin
    Origin := IntToStr(FShareScope) + ' ' + IntToStr(Ord(Kind));
    if Name <> '' then
      Origin := Origin + ':' + Name
    else
      Origin := Origin + '=' + ValueText(Kind, Value, '');
    for Index := 0 to FBound.Count - 1 do
      if FBound[Index].Origin = Origin then
        Exit(':' + FBound[Index].Param);
  end;
  Item := TOrmBound.Create();
  Item.Param := 'h' + IntToStr(FBound.Count);
  Item.What := FTitle + '.CreateQuery';
  Item.Kind := Kind;
  Item.Value := Value;
  Item.Origin := Origin;
  FBound.Add(Item);
  Result := ':' + Item.Param;
end;

function TOrmHql.Written(Piece, Against: THqlPiece): string;
var
  Kind: TOrmKind;
  Value: TOrmValue;
begin
  if not Piece.IsValue then
    Exit(Piece.Sql);
  if Piece.IsNull then
    Exit('null');
  { while checking, a parameter has no value yet: it goes with anything }
  if Piece.Kind = okOther then
  begin
    if FFilter then
      Exit(':formula_' + Piece.Sql);
    Exit(':h');
  end;
  Kind := Piece.Kind;
  Value := Piece.Value;
  if (Against <> nil) and not Against.IsValue then
  begin
    if (Kind = okInteger) and (Against.Kind = okFloat) then
    begin
      Value := OrmFloat(Value.IntValue * 1.0);
      Kind := okFloat;
    end
    else if (Kind <> Against.Kind) and (Against.Kind <> okOther) then
      raise Stop('hql-type', Piece.Position, KindWord(Against.Kind), KindWord(Kind));
    if Against.Column <> nil then
    begin
      Value := StoredValue(Against.Column, Value);
      Kind := StoredKind(Against.Column);
    end;
  end;
  if FFilter then
  begin
    { a fixed filter has no statement of its own to bind values to: they are written in the text,
      so only what cannot be anything but a number }
    if (Kind = okInteger) or (Kind = okBoolean) then
      Exit(IntToStr(Value.IntValue));
    raise OrmFault('where-value', []);
  end;
  Result := BoundAs(Kind, Value, Piece.Sql);
end;

{ Two pieces that are not values to bind must be of types that go together. }
procedure TOrmHql.NeedTogether(Left, Right: THqlPiece);
begin
  if Left.IsValue or Right.IsValue then
    Exit;
  { while checking, what comes from a parameter alone (-:n, coalesce(:a, :b)) has no type yet }
  if (Left.Kind = okOther) or (Right.Kind = okOther) then
    Exit;
  { two objects: of the same table }
  if (Left.EntityTable <> '') and (Right.EntityTable <> '') and (LowerCase(Left.EntityTable) <> LowerCase(Right.EntityTable)) then
    raise Stop('hql-type', Right.Position, Left.EntityName, Right.EntityName);
  if (Left.Kind = Right.Kind) or (IsNumber(Left) and IsNumber(Right)) then
    Exit;
  raise Stop('hql-type', Right.Position, KindWord(Left.Kind), KindWord(Right.Kind));
end;

{ What the class of a "case" or the values of a function have in common: nothing if all of them are open. }
function TOrmHql.CommonOf(Pieces: TList<THqlPiece>): THqlPiece;
var
  Index, Turn: Int;
  Piece: THqlPiece;
  Started, Alike: Boolean;
  TrueText, FalseText: string;
begin
  Result := THqlPiece.Create();
  Result.IsValue := False;
  Result.Column := nil;
  Result.Kind := okOther;
  Result.OnlyValues := True;
  for Index := 0 to Pieces.Count - 1 do
    Result.OnlyValues := Result.OnlyValues and Pieces[Index].IsValue;
  { first what has a type of its own, then the values: it is a value that does not fit }
  for Turn := 0 to 1 do
    for Index := 0 to Pieces.Count - 1 do
    begin
      Piece := Pieces[Index];
      if (Piece.Kind = okOther) or (Piece.IsValue <> (Turn = 1)) then
        Continue;
      if Result.Kind = okOther then
        Result.Kind := Piece.Kind
      else if (Result.Kind <> Piece.Kind) and IsNumber(Result) and IsNumber(Piece) then
        Result.Kind := okFloat
      else if Result.Kind <> Piece.Kind then
        raise Stop('hql-type', Piece.Position, KindWord(Result.Kind), KindWord(Piece.Kind));
    end;
  if Result.Kind <> okBoolean then
    Exit;
  { Booleans kept as texts: those of one column stay as they are, different ones become numbers }
  Started := False;
  Alike := True;
  TrueText := '';
  FalseText := '';
  for Index := 0 to Pieces.Count - 1 do
  begin
    Piece := Pieces[Index];
    if Piece.IsValue then
      Continue;
    if not Started then
    begin
      Started := True;
      Result.Column := Piece.Column;
      if Piece.Column <> nil then
      begin
        TrueText := Piece.Column.TrueText;
        FalseText := Piece.Column.FalseText;
      end;
    end
    else if Piece.Column = nil then
      Alike := Alike and (TrueText = '')
    else
      Alike := Alike and (TrueText = Piece.Column.TrueText) and (FalseText = Piece.Column.FalseText);
  end;
  if Alike then
    Exit;
  Result.Column := nil;
  for Index := 0 to Pieces.Count - 1 do
  begin
    Piece := Pieces[Index];
    if not Piece.IsValue and (Piece.Column <> nil) and (Piece.Column.TrueText <> '') then
    begin
      Piece.Sql := 'case when ' + Piece.Sql + ' is null then null when ' + Piece.Sql + ' = '
        + BoundAs(okText, OrmText(Piece.Column.TrueText), '') + ' then 1 else 0 end';
      Piece.Column := nil;
    end;
  end;
end;

function TOrmHql.WrittenAs(Piece, Common: THqlPiece): string;
begin
  Result := Written(Piece, Common);
  if (FDialect <> odMysql) or FFilter or not Common.OnlyValues or Piece.IsNull then
    Exit;
  { MySQL 8 gives a type to a parameter by what is next to it: with nothing but parameters it can choose the
    wrong one (min(case when … then ? else ? end) of two texts is a number). For a text concat(), not
    cast(): what it gives takes the collation of what it meets }
  case Common.Kind of
    okText: Result := 'concat(' + Result + ')';
    okInteger, okBoolean: Result := 'cast(' + Result + ' as signed)';
    okFloat: Result := '(' + Result + ' + 0e0)';
    okDate: Result := 'cast(concat(' + Result + ') as date)';
    okTime: Result := 'cast(concat(' + Result + ') as time(6))';
    okDateTime, okInstant: Result := 'cast(concat(' + Result + ') as datetime(6))';
  end;
end;

function TOrmHql.BranchOf(Node: THqlNode): THqlPiece;
begin
  if Node.Kind <> hnNull then
    Exit(ValueOf(Node));
  Result := THqlPiece.Create();
  Result.Position := Node.Position;
  Result.IsValue := True;
  Result.IsNull := True;
  Result.Kind := okOther;
end;

function TOrmHql.CaseOf(Node: THqlNode): THqlPiece;
var
  Index, First, KeptDepth: Int;
  Subject, Wanted, Common: THqlPiece;
  Results: TList<THqlPiece>;
  Conditions: TList<String>;
  Text: string;
begin
  KeptDepth := FNotDepth;
  { a condition that is unknown goes on to the next one, like one that is false }
  FNotDepth := 0;
  try
    First := Int(Node.IntValue);
    Results := TList<THqlPiece>.Create();
    Conditions := TList<String>.Create();
    Text := 'case';
    Subject := nil;
    if First = 1 then
    begin
      Subject := ValueOf(Node.Children[0]);
      Subject.Sql := Written(Subject, nil);
      { from here on it is a bound value like any other piece }
      Subject.IsValue := False;
      Text := Text + ' ' + Subject.Sql;
    end;
    Index := First;
    while Index + 1 < Node.Children.Count do
    begin
      if Subject = nil then
        Conditions.Add(ConditionOf(Node.Children[Index]))
      else
      begin
        Wanted := ValueOf(Node.Children[Index]);
        NeedTogether(Subject, Wanted);
        Conditions.Add(Written(Wanted, Subject));
      end;
      Results.Add(BranchOf(Node.Children[Index + 1]));
      Index := Index + 2;
    end;
    if Index < Node.Children.Count then
      Results.Add(BranchOf(Node.Children[Index]));
    Common := CommonOf(Results);
    for Index := 0 to Conditions.Count - 1 do
      Text := Text + ' when ' + Conditions[Index] + ' then ' + WrittenAs(Results[Index], Common);
    if Results.Count > Conditions.Count then
      Text := Text + ' else ' + WrittenAs(Results[Conditions.Count], Common);
    Result := Common;
    Result.Position := Node.Position;
    Result.Sql := Text + ' end';
  finally
    FNotDepth := KeptDepth;
  end;
end;

function TOrmHql.NowOf(const Name: string; At: Int): THqlPiece;
var
  Local: TDateTime;
begin
  Result := nil;
  if (Name <> 'local date') and (Name <> 'local time') and (Name <> 'local datetime') and (Name <> 'local_date') and (Name <> 'local_time')
      and (Name <> 'local_datetime') and (Name <> 'current_date') and (Name <> 'current_time') and (Name <> 'current_timestamp')
      and (Name <> 'instant') then
    Exit;
  { the clock of the program, the same moment for the whole query: that of SQLite is in universal time,
    that of a server in the zone of its session }
  if not FHasNow then
  begin
    FNow := InstantNow();
    FHasNow := True;
  end;
  Local := FNow.ToLocalDateTime(SystemOffset());
  Result := THqlPiece.Create();
  Result.Position := At;
  Result.IsValue := True;
  Result.Column := nil;
  if Name = 'instant' then
  begin
    Result.Kind := okInstant;
    Result.Value := OrmInstant(FNow);
  end
  else if (Pos('datetime', Name) >= 0) or (Pos('timestamp', Name) >= 0) then
  begin
    Result.Kind := okDateTime;
    Result.Value := OrmDateTime(Local);
  end
  else if Pos('date', Name) >= 0 then
  begin
    Result.Kind := okDate;
    Result.Value := OrmDate(Local.Date);
  end
  else
  begin
    Result.Kind := okTime;
    Result.Value := OrmTime(Local.Time);
  end;
end;

{ How many characters, not bytes: the bytes after the first one of a character are between 128 and 191. }
function CharactersOf(const Text: string): Int;
var
  Index: Int;
begin
  Result := 0;
  for Index := 0 to Length(Text) - 1 do
    if (Text[Index] < 128) or (Text[Index] > 191) then
      Result := Result + 1;
end;

{ The letters are those of pasbernate.functions. }
function FitsLetter(const Letter: string; Kind: TOrmKind): Boolean;
begin
  { NULL, or a parameter that has no value yet }
  if (Kind = okOther) or (Letter = 'c') then
    Exit(True);
  Result := False;
  if (Letter = 't') or (Letter = 'x') then
    Result := Kind = okText
  else if (Letter = 'i') or (Letter = 'p') then
    Result := Kind = okInteger
  else if Letter = 'f' then
    Result := Kind = okFloat
  else if Letter = 'n' then
    Result := (Kind = okInteger) or (Kind = okFloat)
  else if Letter = 'D' then
    Result := Kind = okDate
  else if Letter = 'd' then
    Result := (Kind = okDate) or (Kind = okDateTime) or (Kind = okInstant)
  else if Letter = 'h' then
    Result := Kind = okTime
  else if Letter = 'm' then
    Result := (Kind = okDateTime) or (Kind = okInstant)
  else if Letter = 'w' then
    Result := (Kind = okDate) or (Kind = okTime) or (Kind = okDateTime);
end;

{ One of the things given to a function, as SQL. }
function TOrmHql.ArgumentOf(const Letter: string; Node: THqlNode; Piece, Common: THqlPiece): string;
var
  Shown, TypeName: string;
  Space: Int;
begin
  if Letter = 'c' then
    Exit(WrittenAs(Piece, Common));
  if (Letter = 'x') and not IsOpen(Piece) and (Piece.IsNull or (CharactersOf(Piece.Value.Text) <> 1)) then
  begin
    Shown := Node.Text;
    Space := Pos(' ', Shown);
    if Space >= 0 then
      Shown := Copy(Shown, 0, Space);
    raise Stop('hql-one-character', Piece.Position, Shown, '');
  end;
  Result := Written(Piece, nil);
  if FFilter then
    Exit;
  if FDialect = odPostgres then
  begin
    TypeName := '';
    if Letter = 'p' then
      TypeName := 'integer'
    else if Piece.IsNull then
    begin
      { it does not choose a function for a NULL with no type }
      if Letter = 't' then
        TypeName := 'text'
      else if (Letter = 'i') or (Letter = 'n') then
        TypeName := 'bigint'
      else if Letter = 'f' then
        TypeName := 'double precision'
      else if (Letter = 'd') or (Letter = 'D') or (Letter = 'w') then
        TypeName := 'date'
      else if Letter = 'h' then
        TypeName := 'time'
      else if Letter = 'm' then
        TypeName := 'timestamp';
    end;
    if TypeName <> '' then
      Result := 'cast(' + Result + ' as ' + TypeName + ')'
    else if Piece.Kind = okInstant then
      { the parts of an instant are those of universal time, as the other databases keep it }
      Result := 'timezone(' + BoundAs(okText, OrmText('UTC'), '') + ', ' + Result + ')';
  end
  else if (FDialect = odMysql) and Piece.IsValue and not Piece.IsNull then
  begin
    { a date travels as a text: here it must be a date. concat(), or MySQL 8 takes the parameter itself for a
      date with time, and the time of day it is given is lost }
    case Piece.Kind of
      okDate: Result := 'cast(concat(' + Result + ') as date)';
      okTime: Result := 'cast(concat(' + Result + ') as time(6))';
      okDateTime, okInstant: Result := 'cast(concat(' + Result + ') as datetime(6))';
    end;
  end;
end;

{ The SQL of a line of pasbernate.functions, its marks replaced. What the SQL does not use is not written,
  so that no value is bound for nothing. }
function TOrmHql.FunctionSql(Line: TOrmFunction; Node: THqlNode; Pieces: TList<THqlPiece>; Common: THqlPiece): string;
var
  Template, Nulls, Joined: string;
  Arguments: TList<String>;
  Index, Inner, Number: Int;
  Mark: Byte;

  function Argument(Which: Int): string;
  begin
    if Arguments[Which] = '' then
      Arguments[Which] := ArgumentOf(Line.LetterOf(Which), Node, Pieces[Which], Common);
    Result := Arguments[Which];
  end;

begin
  case FDialect of
    odPostgres: Template := Line.Postgres;
    odMysql: Template := Line.Mysql;
  else
    Template := Line.Sqlite;
  end;
  Arguments := TList<String>.Create();
  for Index := 0 to Pieces.Count - 1 do
    Arguments.Add('');
  Result := '';
  Index := 0;
  while Index < Length(Template) do
  begin
    Mark := 0;
    if (Template[Index] = Ord('%')) and (Index + 1 < Length(Template)) then
      Mark := Template[Index + 1];
    Number := Int(Mark) - Ord('1');
    Index := Index + 2;
    if (Number >= 0) and (Number < 9) then
      Result := Result + Argument(Number)
    else if (Mark = Ord('*')) or (Mark = Ord('|')) then
    begin
      Joined := ', ';
      if Mark = Ord('|') then
        Joined := ' || ';
      for Inner := 0 to Pieces.Count - 1 do
      begin
        if Inner > 0 then
          Result := Result + Joined;
        Result := Result + Argument(Inner);
      end;
    end
    else if Mark = Ord('N') then
    begin
      Nulls := '';
      for Inner := 0 to Pieces.Count - 1 do
        if not Pieces[Inner].IsValue or Pieces[Inner].IsNull then
        begin
          if Nulls <> '' then
            Nulls := Nulls + ' or ';
          Nulls := Nulls + Argument(Inner) + ' is null';
        end;
      if Nulls = '' then
        Nulls := Always(False);
      Result := Result + Nulls;
    end
    else if Mark = Ord('Z') then
      Result := Result + BoundAs(okText, OrmText('00'), '')
    else if Mark = Ord('M') then
      Result := Result + BoundAs(okText, OrmText(' 00:00:00'), '')
    else if Mark = Ord('G') then
      Result := Result + BoundAs(okText, OrmText('%.15g'), '')
    else
    begin
      Result := Result + Copy(Template, Index - 2, 1);
      Index := Index - 1;
    end;
  end;
end;

function TOrmHql.FunctionOf(Node: THqlNode): THqlPiece;
var
  Pieces: TList<THqlPiece>;
  Lines: TList<TOrmFunction>;
  Line, Nearest: TOrmFunction;
  Common: THqlPiece;
  Index, Inner, Found, Space, Wrong: Int;
  Known, HasOpen: Boolean;
  Shown, Takes: string;
begin
  if Node.Text = 'elements' then
    raise Stop('hql-elements', Node.Position, '', '');
  { what a message calls it: «trim», not «trim leading» }
  Shown := Node.Text;
  Space := Pos(' ', Shown);
  if Space >= 0 then
    Shown := Copy(Shown, 0, Space);
  Pieces := TList<THqlPiece>.Create();
  HasOpen := False;
  for Index := 0 to Node.Children.Count - 1 do
  begin
    Pieces.Add(ValueOf(Node.Children[Index]));
    HasOpen := HasOpen or (Pieces[Index].Kind = okOther);
  end;
  Lines := OrmFunctions();
  Line := nil;
  Nearest := nil;
  Known := False;
  Found := 0;
  Wrong := -1;
  for Index := 0 to Lines.Count - 1 do
    if Lines[Index].Name = Node.Text then
    begin
      Known := True;
      if not Lines[Index].Accepts(Pieces.Count) then
        Continue;
      Found := Found + 1;
      Nearest := Lines[Index];
      Wrong := -1;
      for Inner := Pieces.Count - 1 downto 0 do
        if not FitsLetter(Lines[Index].LetterOf(Inner), Pieces[Inner].Kind) then
          Wrong := Inner;
      if (Wrong < 0) and (Line = nil) then
        Line := Lines[Index];
    end;
  if not Known and (OrmFunctionUsage(Shown) = Shown) then
    raise Stop('hql-unknown-function', Node.Position, Node.Text, OrmFunctionNames());
  if Nearest = nil then
  begin
    Takes := '«' + OrmFunctionUsage(Shown) + '»';
    if (Shown = 'lower') or (Shown = 'upper') or (Shown = 'length') then
      Takes := OrmFaultText('hql-one-text', [''])
    else if Shown = 'coalesce' then
      Takes := OrmFaultText('hql-two-or-more', ['']);
    raise Stop('hql-arguments', Node.Position, Shown, Takes);
  end;
  if Line = nil then
    raise Stop('hql-type', Pieces[Wrong].Position, Shown, KindWord(Pieces[Wrong].Kind));
  { a fixed filter is translated once for every database; and there a parameter has no type yet, so a
    function with one form for each type cannot be chosen }
  if FFilter and ((not Line.Portable and (Line.Name <> 'length')) or (HasOpen and (Found > 1))) then
    raise OrmFault('where-refused', [Shown]);
  Common := nil;
  if Pos('c', Line.Takes) >= 0 then
    Common := CommonOf(Pieces);
  Result := THqlPiece.Create();
  Result.Position := Node.Position;
  Result.IsValue := False;
  Result.Column := nil;
  if Line.Gives = 'c' then
  begin
    { as the column is stored: a Boolean kept as two texts is still one }
    Result.Kind := Common.Kind;
    Result.Column := Common.Column;
  end
  else if Line.Gives = '1' then
    Result.Kind := Pieces[0].Kind
  else if Line.Gives = 't' then
    Result.Kind := okText
  else if Line.Gives = 'i' then
    Result.Kind := okInteger
  else if Line.Gives = 'f' then
    Result.Kind := okFloat
  else if Line.Gives = 'D' then
    Result.Kind := okDate
  else if Line.Gives = 'h' then
    Result.Kind := okTime
  else
    Result.Kind := okDateTime;
  Result.Sql := FunctionSql(Line, Node, Pieces, Common);
end;

function TOrmHql.PrintOf(Node: THqlNode): string;
var
  Index: Int;
  Piece: THqlPiece;
begin
  { what looks at other rows is never the same }
  if (Node.Kind = hnSubquery) or (Node.Kind = hnQuantified) or (Node.Kind = hnElements) or (Node.Kind = hnExists) or (Node.Kind = hnIsEmpty) or (Node.Kind = hnMember)
      or ((Node.Kind = hnFunction) and (Node.Text = 'size')) then
    Exit('@' + IntToStr(Node.Position));
  if Node.Kind = hnPath then
  begin
    { the column: b.Pages and Pages are the same }
    FEntityAsKey := True;
    try
      Piece := PathOf(Node);
    finally
      FEntityAsKey := False;
    end;
    if Piece.IsValue then
      Exit('now ' + LowerCase(Node.Names[0]));
    Exit(Piece.Sql);
  end;
  Result := IntToStr(Ord(Node.Kind)) + ' ' + IntToStr(Length(Node.Text)) + ' ' + Node.Text + ' ' + IntToStr(Node.IntValue) + ' '
    + FloatToStr(Node.FloatValue);
  if Node.Negated then
    Result := Result + ' not';
  if Node.Distinct then
    Result := Result + ' distinct';
  Result := Result + '(';
  for Index := 0 to Node.Children.Count - 1 do
    Result := Result + PrintOf(Node.Children[Index]) + ';';
  Result := Result + ')';
end;

function TOrmHql.HasValues(Node: THqlNode): Boolean;
var
  Index: Int;
  Piece: THqlPiece;
begin
  if (Node.Kind = hnSubquery) or (Node.Kind = hnQuantified) or (Node.Kind = hnElements) or (Node.Kind = hnExists) or (Node.Kind = hnIsEmpty) or (Node.Kind = hnMember)
      or ((Node.Kind = hnFunction) and (Node.Text = 'size')) then
    Exit(False);
  if Node.Kind = hnPath then
  begin
    FEntityAsKey := True;
    try
      Piece := PathOf(Node);
    finally
      FEntityAsKey := False;
    end;
    Exit(Piece.IsValue or (Pos(':formula_', Piece.Sql) >= 0));
  end;
  Result := (Node.Kind = hnInteger) or (Node.Kind = hnFloat) or (Node.Kind = hnText) or (Node.Kind = hnBoolean) or (Node.Kind = hnParam)
    or ((Node.Kind = hnFunction) and (Pos('local ', Node.Text) = 0));
  for Index := 0 to Node.Children.Count - 1 do
    Result := Result or HasValues(Node.Children[Index]);
end;

{ The rows have been grouped: from here on, what they are grouped by is the same expression wherever it is
  written. On SQLite and PostgreSQL it is, because the same value is the same parameter (FShare). MySQL
  and MariaDB have parameters with no name: each one is different from the others, and MySQL refuses a value
  it does not find in the "group by". There it is written inside a min(), which changes nothing: in a
  group it has one value. }
procedure TOrmHql.KeepGroups(Groups: TList<THqlNode>);
var
  Index: Int;
begin
  FGroupPrints := TList<String>.Create();
  FMatchGroups := False;
  if FDialect <> odMysql then
    Exit;
  for Index := 0 to Groups.Count - 1 do
    if HasValues(Groups[Index]) then
      FGroupPrints.Add(PrintOf(Groups[Index]));
  FMatchGroups := FGroupPrints.Count > 0;
end;

function TOrmHql.ValueOf(Node: THqlNode): THqlPiece;
var
  AsKey: Boolean;
begin
  if not FMatchGroups or (FGroupPrints = nil) then
    Exit(PlainValueOf(Node));
  AsKey := FEntityAsKey;
  if Node.IsCondition() or (Node.Kind = hnNull) or (FGroupPrints.IndexOf(PrintOf(Node)) < 0) then
  begin
    FEntityAsKey := AsKey;
    Exit(PlainValueOf(Node));
  end;
  FEntityAsKey := AsKey;
  FMatchGroups := False;
  try
    Result := PlainValueOf(Node);
  finally
    FMatchGroups := True;
  end;
  Result.Sql := 'min(' + Result.Sql + ')';
end;

function TOrmHql.PlainValueOf(Node: THqlNode): THqlPiece;
var
  Index: Int;
  Left, Right: THqlPiece;
  Table: THqlTable;
  KeptMatch: Boolean;
  Item: TOrmBound;
  Inside: string;
begin
  if Node.IsCondition() then
    raise Stop('hql-not-value', Node.Position, '', '');
  if Node.Kind = hnPath then
    Exit(PathOf(Node));
  Result := THqlPiece.Create();
  Result.Position := Node.Position;
  Result.IsValue := False;
  Result.Column := nil;
  case Node.Kind of
    hnInteger:
      begin
        Result.IsValue := True;
        Result.Kind := okInteger;
        Result.Value := OrmInteger(Node.IntValue);
      end;
    hnFloat:
      begin
        Result.IsValue := True;
        Result.Kind := okFloat;
        Result.Value := OrmFloat(Node.FloatValue);
      end;
    hnText:
      begin
        Result.IsValue := True;
        Result.Kind := okText;
        Result.Value := OrmText(Node.Text);
      end;
    hnBoolean:
      begin
        Result.IsValue := True;
        Result.Kind := okBoolean;
        Result.Value := OrmBoolean(Node.IntValue <> 0);
      end;
    hnNull:
      raise Stop('hql-null-compare', Node.Position, '', '');
    hnSubquery:
      Exit(SubqueryPiece(Node, hlValue));
    hnQuantified:
      { on SQLite the value has a name, for the query that goes around it }
      if FDialect = odSqlite then
        Exit(SubqueryPiece(Node, hlNamed))
      else
        Exit(SubqueryPiece(Node, hlRows));
    hnElements:
      begin
        { the highest or the lowest item of a list: the items are objects, and an object is its key }
        if FFilter then
          raise OrmFault('hql-sub-filter', []);
        Result.Sql := ItemsOf(Node.Children[0], Node.Text + '({key})');
        Result.Kind := FItemPlan.Key.Prop.Kind;
        Result.Column := FItemPlan.Key;
        Result.EntityName := FItemPlan.TypeName;
        Result.EntityTable := FItemPlan.Table;
      end;
    hnTuple:
      raise Stop('hql-tuple-place', Node.Position, '', '');
    hnParam:
      begin
        Result.IsValue := True;
        Result.Sql := Node.Text;
        Item := Given(Node.Text);
        if Item <> nil then
        begin
          if Item.IsList() then
            raise Stop('hql-list-param', Node.Position, Node.Text, '');
          Result.Kind := Item.Kind;
          Result.Value := Item.Value;
          Result.IsNull := Item.IsNull;
        end
        else if FChecking then
          Result.Kind := okOther
        else
          raise OrmFault('hql-param-missing', [Node.Text]);
      end;
    hnAggregate:
      begin
        if FNoAggregates then
          raise Stop('hql-aggregate-where', Node.Position, Node.Text, '');
        Inside := '*';
        Result.Kind := okInteger;
        if Node.Children.Count > 0 then
        begin
          { count(b), count(b.Author): the rows that have that object, and the others are not lost }
          Table := nil;
          if Node.Text = 'count' then
            Table := ObjectOf(Node.Children[0], True);
          if Table <> nil then
            Inside := Table.Alias + '.' + Table.Plan.Key.Column;
          if Inside = '*' then
          begin
            { inside a count or a sum the rows are looked at one by one, whatever they are grouped by }
            KeptMatch := FMatchGroups;
            FMatchGroups := False;
            try
              Left := ValueOf(Node.Children[0]);
            finally
              FMatchGroups := KeptMatch;
            end;
            Inside := Written(Left, nil);
            if ((Node.Text = 'sum') or (Node.Text = 'avg')) and not IsNumber(Left) then
              raise Stop('hql-type', Left.Position, Node.Text, KindWord(Left.Kind));
            if Node.Text <> 'count' then
              Result.Kind := Left.Kind;
            if (Node.Text = 'min') or (Node.Text = 'max') then
              Result.Column := Left.Column;
            if Node.Text = 'avg' then
              Result.Kind := okFloat;
          end;
          if Node.Distinct then
            Inside := 'distinct ' + Inside;
        end;
        Result.Sql := Node.Text + '(' + Inside + ')';
        { PostgreSQL gives a sum of whole numbers as a number with decimals: divided, it would have some }
        if (Node.Text = 'sum') and (Result.Kind = okInteger) and (FDialect = odPostgres) then
          Result.Sql := 'cast(' + Result.Sql + ' as bigint)';
      end;
    hnNegate:
      begin
        Left := ValueOf(Node.Children[0]);
        if not IsNumber(Left) then
          raise Stop('hql-type', Node.Position, '«' + Node.Text + '»', KindWord(Left.Kind));
        { +x is x, and NULL has no sign }
        if (Node.Text = '+') or Left.IsNull then
          Exit(Left);
        Result.Kind := Left.Kind;
        Result.Sql := '(-' + Written(Left, nil) + ')';
      end;
    hnArithmetic:
      begin
        Left := ValueOf(Node.Children[0]);
        Right := ValueOf(Node.Children[1]);
        if not IsNumber(Left) then
          raise Stop('hql-type', Left.Position, '«' + Node.Text + '»', KindWord(Left.Kind));
        if not IsNumber(Right) then
          raise Stop('hql-type', Right.Position, '«' + Node.Text + '»', KindWord(Right.Kind));
        { the remainder is for whole numbers: with decimals PostgreSQL refuses it and SQLite cuts them }
        if (Node.Text = '%') and (Left.Kind = okFloat) then
          raise Stop('hql-type', Left.Position, '«%»', KindWord(Left.Kind));
        if (Node.Text = '%') and (Right.Kind = okFloat) then
          raise Stop('hql-type', Right.Position, '«%»', KindWord(Right.Kind));
        if (Left.Kind = okFloat) or (Right.Kind = okFloat) then
          Result.Kind := okFloat
        else
          Result.Kind := okInteger;
        Inside := Written(Left, nil);
        if (Node.Text = '/') and (Result.Kind = okInteger) and FFilter and not IsOpen(Left) and not IsOpen(Right) then
          { one text for every database: what is left once the remainder is taken off divides with no decimals }
          Result.Sql := '((' + Inside + ' - ' + Inside + ' % ' + Written(Right, nil) + ') / ' + Written(Right, nil) + ')'
        else if (Node.Text = '/') and (Result.Kind = okInteger) and (FDialect = odMysql) then
          { a whole number divided by a whole number is a whole number: «/» would give 1.5 for 3 / 2 }
          Result.Sql := '(' + Inside + ' div ' + Written(Right, nil) + ')'
        else
        begin
          { a case or a function that gives numbers with decimals can give SQLite, which looks at each
            value, two whole numbers to divide }
          if (Node.Text = '/') and (Result.Kind = okFloat) and (FDialect = odSqlite) and not FFilter
              and (Left.IsComposed() or Right.IsComposed()) then
            Inside := Inside + ' * 1.0';
          Result.Sql := '(' + Inside + ' ' + Node.Text + ' ' + Written(Right, nil) + ')';
        end;
      end;
    hnCase:
      Exit(CaseOf(Node));
    hnConcat:
      begin
        { a fixed filter is translated once for every database, and this one is not the same on all }
        if FFilter then
          raise OrmFault('where-refused', ['||']);
        Left := ValueOf(Node.Children[0]);
        Right := ValueOf(Node.Children[1]);
        if (Left.Kind <> okText) and (Left.Kind <> okOther) then
          raise Stop('hql-type', Left.Position, '«||»', KindWord(Left.Kind));
        if (Right.Kind <> okText) and (Right.Kind <> okOther) then
          raise Stop('hql-type', Right.Position, '«||»', KindWord(Right.Kind));
        Result.Kind := okText;
        { on MySQL and MariaDB «||» is «or» }
        if FDialect = odMysql then
          Result.Sql := 'concat(' + Written(Left, nil) + ', ' + Written(Right, nil) + ')'
        else
          Result.Sql := '(' + Written(Left, nil) + ' || ' + Written(Right, nil) + ')';
      end;
    hnFunction:
      begin
        if Node.Text = 'size' then
        begin
          { how many items a list has }
          if Node.Children.Count <> 1 then
            raise Stop('hql-not-list', Node.Position, '', '');
          Result.Kind := okInteger;
          Result.Sql := ItemsOf(Node.Children[0], 'count(*)');
          Exit;
        end;
        Result := NowOf(Node.Text, Node.Position);
        if Result = nil then
          Result := FunctionOf(Node);
      end;
  end;
end;

function TOrmHql.IsOpen(Piece: THqlPiece): Boolean;
begin
  Result := Piece.IsValue and (Piece.Kind = okOther) and not Piece.IsNull;
end;

function TrueValue(Wanted: Boolean; At: Int): THqlPiece;
begin
  Result := THqlPiece.Create();
  Result.Position := At;
  Result.IsValue := True;
  Result.Kind := okBoolean;
  Result.Value := OrmBoolean(Wanted);
end;

function TOrmHql.TruthOf(Node: THqlNode): string;
var
  Piece: THqlPiece;
begin
  Piece := ValueOf(Node);
  if Piece.IsNull then
    Exit('1 = null');
  if IsOpen(Piece) and not FFilter then
    Exit(Always(True));
  if FChecking and not FFilter and (Piece.Kind = okOther) then
    Exit(Always(True));
  if Piece.Kind <> okBoolean then
    raise Stop('hql-not-condition', Node.Position, '', '');
  if Piece.IsValue then
    Exit(Always(Piece.Value.IntValue <> 0));
  Result := Piece.Sql + ' = ' + Written(TrueValue(True, Node.Position), Piece);
end;

function TOrmHql.IsTrueOf(Node: THqlNode): string;
var
  Piece: THqlPiece;
  Wanted: Boolean;
begin
  Wanted := Node.IntValue <> 0;
  Piece := ValueOf(Node.Children[0]);
  if Piece.IsNull then
    Exit(Always(Node.Negated));
  if IsOpen(Piece) and not FFilter then
    Exit(Always(True));
  if Piece.Kind <> okBoolean then
    raise Stop('hql-type', Piece.Position, '«is true»', KindWord(Piece.Kind));
  if Piece.IsValue then
    Exit(Always(((Piece.Value.IntValue <> 0) = Wanted) <> Node.Negated));
  Result := Piece.Sql + ' = ' + Written(TrueValue(Wanted, Node.Position), Piece);
  { where no «not» is around, unknown and false both drop the row: the plain comparison is enough, and
    an index serves it }
  if Node.Negated then
    Result := 'case when ' + Result + ' then 1 else 0 end = 0'
  else if FNotDepth > 0 then
    Result := 'case when ' + Result + ' then 1 else 0 end = 1';
end;

{ After «escape»: one character, always as a parameter. }
function TOrmHql.EscapeOf(Node: THqlNode; IgnoreCase: Boolean): string;
var
  Piece: THqlPiece;
  Index, Characters: Int;
  Letter: Boolean;
  Sign: Byte;
begin
  Piece := ValueOf(Node);
  if not IsOpen(Piece) then
  begin
    Characters := 0;
    Letter := False;
    if not Piece.IsNull and (Piece.Kind = okText) then
      for Index := 0 to Length(Piece.Value.Text) - 1 do
      begin
        Sign := Piece.Value.Text[Index];
        { the bytes after the first one of a character are between 128 and 191 }
        if (Sign < 128) or (Sign > 191) then
          Characters := Characters + 1;
        if (Sign > 127) or ((Sign >= Ord('a')) and (Sign <= Ord('z'))) or ((Sign >= Ord('A')) and (Sign <= Ord('Z'))) then
          Letter := True;
      end;
    { with «ilike» the pattern is put in lowercase where the database has no «ilike»: a letter would change }
    if (Characters <> 1) or (IgnoreCase and Letter) then
      raise Stop('hql-escape', Node.Position, '', '');
  end;
  Result := ' escape ' + Written(Piece, nil);
end;

{ x in (a, b), x in :list: the list is written out here, a parameter for each value; the tree, which
  is shared, is not touched. }
function TOrmHql.InListOf(Node: THqlNode): string;
var
  Index, Inner, Before: Int;
  Left, Piece: THqlPiece;
  Values: TList<THqlPiece>;
  Item: TOrmBound;
  Builder: TStringBuilder;

  procedure AddOne(Kind: TOrmKind; const Value: TOrmValue);
  begin
    Piece := THqlPiece.Create();
    Piece.Position := Node.Children[Index].Position;
    Piece.IsValue := True;
    Piece.Kind := Kind;
    Piece.Value := Value;
    Values.Add(Piece);
  end;

begin
  Before := FBound.Count;
  Left := OperandOf(Node.Children[0]);
  Values := TList<THqlPiece>.Create();
  for Index := 1 to Node.Children.Count - 1 do
  begin
    Item := nil;
    if Node.Children[Index].Kind = hnParam then
      Item := Given(Node.Children[Index].Text);
    if (Item <> nil) and (Item.Integers <> nil) then
      for Inner := 0 to Item.Integers.Count - 1 do
        AddOne(okInteger, OrmInteger(Item.Integers[Inner]))
    else if (Item <> nil) and (Item.Texts <> nil) then
      for Inner := 0 to Item.Texts.Count - 1 do
        AddOne(okText, OrmText(Item.Texts[Inner]))
    else
      Values.Add(OperandOf(Node.Children[Index]));
  end;
  if Values.Count = 0 then
  begin
    { only SQLite accepts «in ()». Nothing is in an empty list, whatever is at the left: what that
      side had to bind is no longer in the statement }
    while FBound.Count > Before do
      FBound.Delete(FBound.Count - 1);
    Exit(Always(Node.Negated));
  end;
  Builder := TStringBuilder.Create();
  Left.Sql := Written(Left, nil);
  { from here on it is a bound value like any other piece }
  Left.IsValue := False;
  Builder.Append(Left.Sql);
  if Node.Negated then
    Builder.Append(' not');
  Builder.Append(' in (');
  for Index := 0 to Values.Count - 1 do
  begin
    NeedTogether(Left, Values[Index]);
    if Index > 0 then
      Builder.Append(', ');
    Builder.Append(Written(Values[Index], Left));
  end;
  Builder.Append(')');
  Result := Builder.ToString();
end;

{ A date never assigned is sent as NULL (TOrmDatabase.ParamDate). }
function IsNoDate(Piece: THqlPiece): Boolean;
var
  Day: TDate;
begin
  Result := False;
  if Piece.Kind = okDate then
    Day := Piece.Value.Date
  else if Piece.Kind = okDateTime then
    Day := Piece.Value.DateTime.Date
  else
    Exit;
  Result := (Day.Year = 0) and (Day.Month = 0) and (Day.Day = 0);
end;

function TOrmHql.ConditionOf(Node: THqlNode): string;
var
  Left, Right, High: THqlPiece;
  LeftSql, FirstSql, SecondSql, Word: string;
  Nothing: THqlNode;

  { Left and Right as SQL, each bound as the other wants it. }
  procedure Both;
  begin
    NeedTogether(Left, Right);
    if Left.IsValue and not Right.IsValue then
    begin
      SecondSql := Right.Sql;
      FirstSql := Written(Left, Right);
    end
    else
    begin
      FirstSql := Written(Left, nil);
      SecondSql := Written(Right, Left);
    end;
  end;

begin
  Result := '';
  if not Node.IsCondition() then
    Exit(TruthOf(Node));
  case Node.Kind of
    hnAnd:
      Result := '(' + ConditionOf(Node.Children[0]) + ' and ' + ConditionOf(Node.Children[1]) + ')';
    hnOr:
      Result := '(' + ConditionOf(Node.Children[0]) + ' or ' + ConditionOf(Node.Children[1]) + ')';
    hnNot:
      begin
        FNotDepth := FNotDepth + 1;
        try
          Result := 'not (' + ConditionOf(Node.Children[0]) + ')';
        finally
          FNotDepth := FNotDepth - 1;
        end;
      end;
    hnExists:
      Result := 'exists ' + SubqueryOf(Node.Sub, Node.Position, hlExists, 0, TList<THqlPiece>.Create());
    hnCompare:
      begin
        if (Node.Children[0].Kind = hnNull) or (Node.Children[1].Kind = hnNull) then
          raise Stop('hql-null-compare', Node.Position, '', '');
        if (Node.Children[0].Kind = hnTuple) or (Node.Children[1].Kind = hnTuple) then
          Exit(TupleCondition(Node));
        if (Node.Text = '=') or (Node.Text = '<>') then
        begin
          Left := OperandOf(Node.Children[0]);
          Right := OperandOf(Node.Children[1]);
        end
        else
        begin
          Left := ValueOf(Node.Children[0]);
          Right := ValueOf(Node.Children[1]);
        end;
        Both();
        if Node.Children[1].Kind <> hnQuantified then
          Result := FirstSql + ' ' + Node.Text + ' ' + SecondSql
        else if (Node.Text = '=') and (Node.Children[1].Text = 'any') then
          { the same thing in SQL, and the form the databases plan best }
          Result := FirstSql + ' in ' + SecondSql
        else if (Node.Text = '<>') and (Node.Children[1].Text = 'all') then
          Result := FirstSql + ' not in ' + SecondSql
        else if FDialect <> odSqlite then
          Result := FirstSql + ' ' + Node.Text + ' ' + Node.Children[1].Text + ' ' + SecondSql
        else
        begin
          { SQLite has neither all nor any: some row for which it holds; no row for which it does
            not hold. Where no «not» is around, unknown and false both drop the row and these two
            forms, which stop at the first row, are enough; under a «not» the result has the three
            values of SQL: with a NULL among the rows it is unknown, and the row is dropped as on
            the other databases }
          LeftSql := NewAlias();
          if (FNotDepth > 0) and (Node.Children[1].Text = 'any') then
            Result := '(select case when max((' + FirstSql + ' ' + Node.Text + ' ' + LeftSql + '.col_0) is true) = 1 then 1 when max(('
              + FirstSql + ' ' + Node.Text + ' ' + LeftSql + '.col_0) is null) = 1 then null else 0 end from ' + SecondSql + ' ' + LeftSql + ')'
          else if FNotDepth > 0 then
            Result := '(select case when max((' + FirstSql + ' ' + Node.Text + ' ' + LeftSql + '.col_0) is false) = 1 then 0 when max(('
              + FirstSql + ' ' + Node.Text + ' ' + LeftSql + '.col_0) is null) = 1 then null else 1 end from ' + SecondSql + ' ' + LeftSql + ')'
          else if Node.Children[1].Text = 'any' then
            Result := 'exists (select 1 from ' + SecondSql + ' ' + LeftSql + ' where ' + FirstSql + ' ' + Node.Text + ' '
              + LeftSql + '.col_0)'
          else
            Result := 'not exists (select 1 from ' + SecondSql + ' ' + LeftSql + ' where (' + FirstSql + ' ' + Node.Text + ' '
              + LeftSql + '.col_0) is not true)';
        end;
      end;
    hnLike:
      begin
        Left := ValueOf(Node.Children[0]);
        Right := ValueOf(Node.Children[1]);
        if not Left.IsValue and (Left.Kind <> okText) and (Left.Kind <> okOther) then
          raise Stop('hql-type', Left.Position, '«' + Node.Text + '»', KindWord(Left.Kind));
        if not Right.IsValue and (Right.Kind <> okText) and (Right.Kind <> okOther) then
          raise Stop('hql-type', Right.Position, '«' + Node.Text + '»', KindWord(Right.Kind));
        Both();
        Word := ' ' + Node.Text + ' ';
        if (Node.Text = 'ilike') and (FDialect <> odPostgres) then
        begin
          { only PostgreSQL has it }
          FirstSql := 'lower(' + FirstSql + ')';
          SecondSql := 'lower(' + SecondSql + ')';
          Word := ' like ';
        end;
        if Node.Negated then
          Word := ' not' + Word;
        Result := FirstSql + Word + SecondSql;
        if Node.Children.Count = 3 then
          Result := Result + EscapeOf(Node.Children[2], Node.Text = 'ilike');
      end;
    hnMember:
      begin
        Left := OperandOf(Node.Children[0]);
        Result := 'exists ' + ItemsWith(Node.Children[1], '1', Left);
        if Node.Negated then
          Result := 'not ' + Result;
      end;
    hnDistinctFrom:
      begin
        { a fixed filter is translated once for every database, and this one is not the same on all }
        if FFilter then
          raise OrmFault('where-refused', ['is distinct from']);
        if (Node.Children[0].Kind = hnTuple) or (Node.Children[1].Kind = hnTuple) then
          Exit(TupleCondition(Node));
        if (Node.Children[0].Kind = hnNull) or (Node.Children[1].Kind = hnNull) then
        begin
          { from NULL: "is not null" }
          Nothing := THqlNode.Create(hnIsNull, Node.Position);
          Nothing.Negated := not Node.Negated;
          if Node.Children[0].Kind = hnNull then
            Nothing.Children.Add(Node.Children[1])
          else
            Nothing.Children.Add(Node.Children[0]);
          if Nothing.Children[0].Kind = hnNull then
            Exit(Always(Node.Negated));
          Exit(ConditionOf(Nothing));
        end;
        Left := OperandOf(Node.Children[0]);
        Right := OperandOf(Node.Children[1]);
        Both();
        if FDialect = odMysql then
        begin
          Result := '(' + FirstSql + ' <=> ' + SecondSql + ')';
          if not Node.Negated then
            Result := 'not ' + Result;
        end
        else
        begin
          Word := ' is distinct from ';
          if Node.Negated then
            Word := ' is not distinct from ';
          { the name SQLite has always had for it }
          if FDialect = odSqlite then
            Word := ' is not ';
          if (FDialect = odSqlite) and Node.Negated then
            Word := ' is ';
          Result := '(' + FirstSql + Word + SecondSql + ')';
        end;
      end;
    hnIn:
      begin
        if Node.Children[0].Kind = hnTuple then
          Exit(TupleIn(Node));
        if (Node.Children.Count <> 2) or (Node.Children[1].Kind <> hnSubquery) then
          Exit(InListOf(Node));
        Left := OperandOf(Node.Children[0]);
        LeftSql := Written(Left, nil);
        if Left.IsValue then
        begin
          { from here on it is a bound value like any other piece }
          Left.IsValue := False;
          Left.Sql := LeftSql;
        end;
        { the rows of a subquery: it brings its own parentheses }
        Right := SubqueryPiece(Node.Children[1], hlRows);
        NeedTogether(Left, Right);
        Result := LeftSql;
        if Node.Negated then
          Result := Result + ' not';
        Result := Result + ' in ' + Right.Sql;
      end;
    hnBetween:
      begin
        Left := ValueOf(Node.Children[0]);
        LeftSql := Written(Left, nil);
        if Left.IsValue then
        begin
          Left.IsValue := False;
          Left.Sql := LeftSql;
        end;
        Right := ValueOf(Node.Children[1]);
        High := ValueOf(Node.Children[2]);
        NeedTogether(Left, Right);
        NeedTogether(Left, High);
        Result := LeftSql;
        if Node.Negated then
          Result := Result + ' not';
        Result := Result + ' between ' + Written(Right, Left) + ' and ' + Written(High, Left);
      end;
    hnIsTrue:
      Result := IsTrueOf(Node);
    hnIsEmpty:
      begin
        Result := 'exists ' + ItemsOf(Node.Children[0], '1');
        if not Node.Negated then
          Result := 'not ' + Result;
      end;
    hnIsNull:
      begin
        Left := OperandOf(Node.Children[0]);
        { a value is NULL or not before the database is asked: «:name is null or …» is common, and
          PostgreSQL does not know the type of a parameter that is only looked at this way }
        if Left.IsValue and not (FFilter and IsOpen(Left)) then
          Exit(Always(IsOpen(Left) or ((Left.IsNull or IsNoDate(Left)) <> Node.Negated)));
        Result := Written(Left, nil);
        if Node.Negated then
          Result := Result + ' is not null'
        else
          Result := Result + ' is null';
      end;
  end;
end;

function TOrmHql.IsEntityQuery: Boolean;
var
  Only: THqlNode;
begin
  { objects put together by a "union" are read like those of a "select" }
  if FStatement.Members.Count > 0 then
    Exit(False);
  if FStatement.Selected.Count = 0 then
    Exit(True);
  Result := False;
  if (FStatement.Selected.Count = 1) and (FStatement.Selected[0].Name = '') then
  begin
    Only := FStatement.Selected[0].Value;
    Result := (Only.Kind = hnPath) and (Only.Names.Count = 1) and (FStatement.Alias <> '')
      and (LowerCase(Only.Names[0]) = FStatement.Alias);
  end;
end;

function TOrmHql.OrderedBy(Order: THqlOrder; const Sql, Again: string): string;
begin
  Result := Sql;
  if Order.Descending then
    Result := Result + ' desc';
  if Order.Nulls = hoNullsAsDatabase then
    Exit;
  if FDialect <> odMysql then
  begin
    if Order.Nulls = hoNullsFirst then
      Result := Result + ' nulls first'
    else
      Result := Result + ' nulls last';
  end
  else if Order.Nulls = hoNullsFirst then
    Result := Again + ' is null desc, ' + Result
  else
    Result := Again + ' is null, ' + Result;
end;

{ Everything a translation starts from: no parameters yet, and the class of the statement as t0. }
function TOrmHql.StartMain: THqlTable;
begin
  FTables := TList<THqlTable>.Create();
  FBound := TList<TOrmBound>.Create();
  FColumns := TList<THqlPiece>.Create();
  FNames := TList<String>.Create();
  FOuter := TList<TList<THqlTable>>.Create();
  FShare := False;
  FShareScope := 0;
  FGroupPrints := nil;
  FMatchGroups := False;
  FHasNow := False;
  FChanging := False;
  FNeededPaths := TList<String>.Create();
  FNeeded := TList<String>.Create();
  FAliases := 1;
  Result := THqlTable.Create();
  Result.Alias := 't0';
  Result.Name := FStatement.Alias;
  Result.Path := '';
  Result.Plan := FPlan;
  Result.Parent := nil;
  Result.Link := nil;
  Result.JoinSql := '';
  Result.Fetched := False;
  Result.Declared := True;
  Result.RelatedClass := OrmClassNamed(FPlan.TypeName);
  FTables.Add(Result);
  FMainFilters := TList<String>.Create();
  if FPlan.Where <> '' then
    FMainFilters.Add(OrmFilterSql(FPlan, 't0.'));
end;

{ The name of a table with no schema before it and no quotes around it. }
function BareTable(const Table: string): string;
var
  Index: Int;
begin
  Result := '';
  for Index := 0 to Length(Table) - 1 do
    if Table[Index] = '.' then
      Result := ''
    else if IsNameByte(Table[Index]) then
      Result := Result + Copy(Table, Index, 1);
end;

{ In an "update" or a "delete" there is one table. A path with dots is then a query of its own, which reads
  the linked object of the row ("(select t1.name from authors t1 where t1.id = t0.author_id)"). EnterLink opens
  it, and gives the rest of the path, to be resolved from the linked object; LeaveLink closes it. With Needed the
  rows with no linked object are not changed, as with the inner join of HQL: that it exists becomes one more
  condition of the statement. }
function TOrmHql.EnterLink(Node: THqlNode; Index: Int; Link: TOrmLink): THqlNode;
var
  Table: THqlTable;
  RelatedClass: TOrmClass;
  Step: Int;
begin
  Table := THqlTable.Create();
  { not a name a query can have }
  Table.Name := '#';
  Table.Alias := NewAlias();
  Table.Path := '';
  Table.Plan := RelatedPlan(FTables[0].Plan, Link, RelatedClass);
  Table.RelatedClass := RelatedClass;
  Table.Parent := nil;
  Table.Link := nil;
  Table.JoinSql := '';
  Table.Declared := True;
  FOuter.Add(FTables);
  FTables := TList<THqlTable>.Create();
  FTables.Add(Table);
  Result := THqlNode.Create(hnPath, Node.Position);
  Result.Names.Add('#');
  for Step := Index + 1 to Node.Names.Count - 1 do
    Result.Names.Add(Node.Names[Step]);
end;

function TOrmHql.LeaveLink(Link: TOrmLink; const What: string; Needed: Boolean): string;
var
  Table: THqlTable;
  Index: Int;
  Path, From: string;
begin
  Table := FTables[0];
  From := ' from ' + Table.Plan.Table + ' ' + Table.Alias;
  Path := Link.Nested.LowerName;
  for Index := 1 to FTables.Count - 1 do
  begin
    From := From + FTables[Index].JoinSql;
    Path := Path + '.' + FTables[Index].Link.Nested.LowerName;
  end;
  From := From + ' where ' + Table.Alias + '.' + Table.Plan.Key.Column + ' = t0.' + FPlan.ColumnOf(Link.By).Column
    + OrmAndFilter(Table.Plan, Table.Alias + '.') + ')';
  Result := '(select ' + What + From;
  if Needed and (FNeededPaths.IndexOf(Path) < 0) then
  begin
    FNeededPaths.Add(Path);
    FNeeded.Add('exists (select 1' + From);
  end;
  FTables := FOuter[FOuter.Count - 1];
  FOuter.Delete(FOuter.Count - 1);
end;

function TOrmHql.AtTopOfChange: Boolean;
begin
  Result := FChanging and (FOuter.Count = 0);
end;

{ What an assignment writes into: the column of a property, or of a link to one object. Target is what the
  value is compared with, to see that it fits. }
function TOrmHql.AssignedColumn(Path: THqlNode; out Target: THqlPiece): TOrmColumn;
var
  Index: Int;
  Link: TOrmLink;
  Related: TOrmPlan;
  RelatedClass: TOrmClass;
  Whole: string;
begin
  Whole := Path.Names[0];
  for Index := 1 to Path.Names.Count - 1 do
    Whole := Whole + '.' + Path.Names[Index];
  StartOf(Path, Index);
  if Path.Names.Count - Index <> 1 then
    raise Stop('hql-set-path', Path.Position, Whole, '');
  Target := THqlPiece.Create();
  Target.Position := Path.Position;
  Target.IsValue := False;
  Result := FPlan.ColumnOf(Path.Names[Index]);
  if (Result = nil) and (LowerCase(Path.Names[Index]) = 'id') then
    Result := FPlan.Key;
  if Result <> nil then
  begin
    Target.Kind := Result.Prop.Kind;
    Target.Column := Result;
  end
  else
  begin
    Link := FPlan.LinkOf(Path.Names[Index]);
    if Link = nil then
      raise Stop('hql-no-property', Path.Position, FPlan.TypeName, Path.Names[Index]);
    if Link.IsList then
      raise Stop('hql-set-path', Path.Position, Whole, '');
    { a linked object: its key, in the column of the link }
    Related := RelatedPlan(FPlan, Link, RelatedClass);
    Result := FPlan.ColumnOf(Link.By);
    Target.Kind := Related.Key.Prop.Kind;
    Target.Column := Related.Key;
    Target.EntityName := Related.TypeName;
    Target.EntityTable := Related.Table;
  end;
  if Result = FPlan.Key then
    raise Stop('hql-set-key', Path.Position, Whole, '');
  if Result.Formula <> '' then
    raise Stop('hql-set-computed', Path.Position, Whole, '');
end;

{ The SQL of what is assigned. Direct: nothing of the row is read to know it. }
function TOrmHql.AssignedValue(Node: THqlNode; Target: THqlPiece; out Direct: Boolean): string;
var
  Piece, Whole: THqlPiece;
  TrueText, FalseText, IsTrue: string;

  { true or false as the column keeps it }
  function Stored(Value: Boolean): string;
  var
    Item: THqlPiece;
  begin
    Item := THqlPiece.Create();
    Item.Position := Node.Position;
    Item.IsValue := True;
    Item.Kind := okBoolean;
    Item.Value := OrmBoolean(Value);
    Result := Written(Item, Target);
    if FDialect = odMysql then
    begin
      { see WrittenAs: MySQL has to be told the type of two parameters with nothing beside }
      if Target.Column.TrueText <> '' then
        Result := 'concat(' + Result + ')'
      else
        Result := 'cast(' + Result + ' as signed)';
    end;
  end;

begin
  Direct := Node.Kind = hnNull;
  if Direct then
    Exit('null');
  Piece := OperandOf(Node);
  Direct := Piece.IsValue;
  NeedTogether(Target, Piece);
  if Piece.IsValue then
    Exit(Written(Piece, Target));
  { PostgreSQL and MySQL would round it, SQLite would keep the decimals in a column of whole numbers }
  if (Target.Kind = okInteger) and (Piece.Kind = okFloat) then
    raise Stop('hql-type', Piece.Position, KindWord(okInteger), KindWord(okFloat));
  Result := Piece.Sql;
  if (Target.Kind <> okBoolean) or (Piece.Kind <> okBoolean) then
    Exit;
  TrueText := '';
  FalseText := '';
  if Piece.Column <> nil then
  begin
    TrueText := Piece.Column.TrueText;
    FalseText := Piece.Column.FalseText;
  end;
  if (TrueText = Target.Column.TrueText) and (FalseText = Target.Column.FalseText) then
    Exit;
  { a Boolean kept in another way }
  if TrueText = '' then
    IsTrue := Piece.Sql + ' <> 0'
  else
    IsTrue := Piece.Sql + ' = ' + BoundAs(okText, OrmText(TrueText), '');
  Result := 'case when ' + Piece.Sql + ' is null then null when ' + IsTrue + ' then ' + Stored(True) + ' else ' + Stored(False) + ' end';
end;

{ The statement of an "update" or a "delete".

  On every database it does what the standard says: all the values and the condition are read from the rows
  as they were before the statement. Where a database would do otherwise, the rows are chosen and the
  values worked out first, in a table of its own ("told"), and written afterwards:
  - MySQL and MariaDB assign from left to right, and an assignment sees the ones before it; and MySQL
    refuses a query on the table that is being changed;
  - SQLite works out the values row by row, so a query on the same table sees the rows already changed. }
function TOrmHql.ChangeSql: string;
var
  Main: THqlTable;
  Columns, Lowered, Values: TList<String>;
  Directs: TList<Boolean>;
  Target: THqlPiece;
  Column: TOrmColumn;
  Index, Inner: Int;
  Direct, Updating, Before: Boolean;
  Conditions, Pairs, Told, Prefix, Own, Key, Text: string;
begin
  Updating := FStatement.Action = haUpdate;
  Main := StartMain();
  FChanging := True;
  FNoAggregates := True;
  if Updating then
    NeedWritable(FPlan, 'update')
  else
    NeedWritable(FPlan, 'delete');
  Key := Main.Plan.Key.Column;
  Own := BareTable(FPlan.Table);
  Columns := TList<String>.Create();
  Lowered := TList<String>.Create();
  Values := TList<String>.Create();
  Directs := TList<Boolean>.Create();
  Before := False;
  if FStatement.Versioned and (FPlan.Version = nil) then
    raise Stop('hql-no-version', FStatement.ClassPosition, FPlan.TypeName, '');
  for Index := 0 to FStatement.Assignments.Count - 1 do
  begin
    Column := AssignedColumn(FStatement.Assignments[Index].Path, Target);
    if (Lowered.IndexOf(LowerCase(Column.Column)) >= 0) or (FStatement.Versioned and (Column = FPlan.Version)) then
      raise Stop('hql-set-twice', FStatement.Assignments[Index].Path.Position, Column.Prop.Name, '');
    Text := AssignedValue(FStatement.Assignments[Index].Value, Target, Direct);
    if FDialect = odMysql then
      for Inner := 0 to Columns.Count - 1 do
        Before := Before or MentionsName(Text, Columns[Inner]);
    Columns.Add(Column.Column);
    Lowered.Add(LowerCase(Column.Column));
    Values.Add(Text);
    Directs.Add(Direct);
    if FDialect <> odPostgres then
      Before := Before or MentionsName(Text, Own);
  end;
  Conditions := '';
  for Index := 0 to FMainFilters.Count - 1 do
  begin
    if Conditions <> '' then
      Conditions := Conditions + ' and ';
    Conditions := Conditions + FMainFilters[Index];
  end;
  if FStatement.Where <> nil then
  begin
    if Conditions <> '' then
      Conditions := Conditions + ' and ';
    Conditions := Conditions + '(' + ConditionOf(FStatement.Where) + ')';
  end;
  for Index := 0 to FNeeded.Count - 1 do
  begin
    if Conditions <> '' then
      Conditions := Conditions + ' and ';
    Conditions := Conditions + FNeeded[Index];
  end;
  if Conditions <> '' then
    Conditions := ' where ' + Conditions;
  if (FDialect = odMysql) or ((FDialect = odSqlite) and Updating) then
    Before := Before or MentionsName(Conditions, Own);
  Prefix := '';
  if FDialect = odMysql then
    Prefix := 't0.';
  Pairs := '';
  Told := '(select t0.' + Key + ' as set_key';
  for Index := 0 to Columns.Count - 1 do
  begin
    if Index > 0 then
      Pairs := Pairs + ', ';
    Pairs := Pairs + Prefix + Columns[Index] + ' = ';
    if Before and not Directs[Index] then
    begin
      Told := Told + ', ' + Values[Index] + ' as set_' + IntToStr(Index);
      Pairs := Pairs + 'told.set_' + IntToStr(Index);
    end
    else
      Pairs := Pairs + Values[Index];
  end;
  { last: on MySQL whoever reads the version has read it by now }
  if FStatement.Versioned then
    Pairs := Pairs + ', ' + Prefix + FPlan.Version.Column + ' = t0.' + FPlan.Version.Column + ' + 1';
  Told := Told + ' from ' + FPlan.Table + ' t0' + Conditions;
  { a limit, or the database could put this query and the one around it together again }
  if FDialect = odMysql then
    Told := Told + ' limit 18446744073709551615';
  Told := Told + ') told';
  if Updating then
  begin
    Result := 'update ' + FPlan.Table + ' as t0';
    if not Before then
      Exit(Result + ' set ' + Pairs + Conditions);
    if FDialect = odMysql then
      Exit(Result + ' join ' + Told + ' on told.set_key = t0.' + Key + ' set ' + Pairs);
    Exit(Result + ' set ' + Pairs + ' from ' + Told + ' where told.set_key = t0.' + Key);
  end;
  if FDialect <> odMysql then
    Exit('delete from ' + FPlan.Table + ' as t0' + Conditions);
  Result := 'delete t0 from ' + FPlan.Table + ' as t0';
  if Before then
    Result := Result + ' join ' + Told + ' on told.set_key = t0.' + Key
  else
    Result := Result + Conditions;
end;

function TOrmHql.Execute: Int;
var
  Sql: string;
begin
  if FStatement.Action = haSelect then
    raise OrmFault('hql-not-change', [FTitle]);
  Sql := ChangeSql();
  Result := FDao.ExecuteComposed(Sql, FBound);
end;

procedure TOrmHql.NeedOneForEach(Node: THqlNode; const Sql: string);
var
  Index, Step: Int;
  Named: string;
begin
  for Index := 0 to FTables.Count - 1 do
    if FTables[Index].Many and MentionsName(Sql, FTables[Index].Alias) then
    begin
      { it would be one more column of what is distinct, and an object would be there once for each of its values }
      Named := FTables[Index].Name;
      if Node.Kind = hnPath then
      begin
        Named := Node.Names[0];
        for Step := 1 to Node.Names.Count - 1 do
          Named := Named + '.' + Node.Names[Step];
      end;
      raise Stop('hql-distinct-order', Node.Position, Named, '');
    end;
end;

{ What reads rows is not for an "update" or a "delete". }
procedure TOrmHql.NeedReading;
begin
  if FStatement.Action <> haSelect then
    raise OrmFault('hql-change', [FTitle]);
end;

function TOrmHql.Translated(Counting: Boolean): string;
var
  Index, Named: Int;
  Main, Table: THqlTable;
  Conditions, Order, Selected, From, Extra, Grouping, One, Again: string;
  Inner: Int;
  Piece: THqlPiece;
  Entities, Objects, Wrapped: Boolean;
  Sorted: THqlNode;
  Groups: TList<THqlNode>;
begin
  NeedReading();
  if FStatement.Members.Count > 0 then
    Exit(SetTranslated(Counting));
  Extra := '';
  Entities := IsEntityQuery();
  Main := StartMain();
  { joins and "where" look at the rows one by one: count, sum and the like have no place there }
  FNoAggregates := True;
  FListFetches := TList<String>.Create();
  FFetchConditions := '';
  for Index := 0 to FStatement.Joins.Count - 1 do
    JoinOf(FStatement.Joins[Index]);
  Conditions := FFetchConditions;
  for Index := 0 to FMainFilters.Count - 1 do
  begin
    if Conditions <> '' then
      Conditions := Conditions + ' and ';
    Conditions := Conditions + FMainFilters[Index];
  end;
  if FStatement.Where <> nil then
  begin
    if Conditions <> '' then
      Conditions := Conditions + ' and ';
    Conditions := Conditions + '(' + ConditionOf(FStatement.Where) + ')';
  end;
  if Conditions <> '' then
    Conditions := ' where ' + Conditions;
  FNoAggregates := False;
  { from here on the same value is one parameter: «group by b.Pages / 10» and the «b.Pages / 10» selected must
    be one expression for the database, and two parameters are two expressions (KeepGroups has the rest) }
  FShare := (FDialect <> odMysql) and ((FStatement.Groups.Count > 0) or FStatement.Distinct);
  Groups := GroupsOf(FStatement);
  Grouping := GroupingOf(Groups);
  KeepGroups(Groups);
  if FStatement.Having <> nil then
    Grouping := Grouping + ' having ' + ConditionOf(FStatement.Having);
  Selected := '';
  Objects := False;
  Wrapped := (Grouping <> '') or (FStatement.Distinct and (not Entities or Main.MayMiss));
  if not Entities then
    for Index := 0 to FStatement.Selected.Count - 1 do
    begin
      if Index > 0 then
        Selected := Selected + ', ';
      Table := ObjectOf(FStatement.Selected[Index].Value, False);
      if Table <> nil then
      begin
        { an object: all its columns, each with the number of what is selected in front of its name }
        Objects := True;
        Piece := ObjectPiece(Table, FStatement.Selected[Index].Value.Position);
        Piece.KeyName := 'col_' + IntToStr(Index) + '_' + Table.Plan.Key.Column;
        Selected := Selected + OrmSelectList(Table.Plan, Table.Alias + '.', 'col_' + IntToStr(Index) + '_');
      end
      else
      begin
        Piece := ValueOf(FStatement.Selected[Index].Value);
        Selected := Selected + Written(Piece, nil) + ' as col_' + IntToStr(Index);
        Wrapped := Wrapped or HasAggregate(FStatement.Selected[Index].Value);
      end;
      FColumns.Add(Piece);
      FNames.Add(FStatement.Selected[Index].Name);
    end;
  if Objects then
    for Index := 0 to FStatement.Joins.Count - 1 do
      if FStatement.Joins[Index].Fetch then
        raise Stop('hql-fetch-select', FStatement.Joins[Index].Path.Position, '', '');
  if Counting and not Entities and not Objects then
    raise OrmFault('hql-count-grouped', [FTitle]);
  Order := '';
  if Counting and not FFilter then
  begin
    { the order does not count, the objects it goes through do: a row without them is not among those List gives }
    Inner := FBound.Count;
    for Index := 0 to FStatement.Orders.Count - 1 do
    begin
      Sorted := FStatement.Orders[Index].Value;
      if (Sorted.Kind <> hnInteger) and (Entities or (SelectedAt(FStatement, Sorted, FColumns) < 0)) then
        SortedOf(Sorted);
    end;
    while FBound.Count > Inner do
      FBound.Delete(FBound.Count - 1);
  end;
  if not Counting then
  begin
    for Index := 0 to FStatement.Orders.Count - 1 do
    begin
      Sorted := FStatement.Orders[Index].Value;
      Named := -1;
      if not Entities then
        Named := SelectedAt(FStatement, Sorted, FColumns)
      else if (Sorted.Kind = hnInteger) and (Sorted.IntValue <> 1) then
        raise Stop('hql-order-position', Sorted.Position, IntToStr(Sorted.IntValue), '');
      Again := '';
      if Named >= 0 then
      begin
        One := 'col_' + IntToStr(Named);
        if FColumns[Named].ObjectTable <> nil then
          One := FColumns[Named].KeyName;
        Again := One;
        { MariaDB does not let the name of a count or a sum be used inside an expression }
        if (FDialect = odMysql) and (FStatement.Orders[Index].Nulls <> hoNullsAsDatabase)
            and (FColumns[Named].ObjectTable = nil)
            and ((FStatement.Groups.Count > 0) or HasAggregate(FStatement.Selected[Named].Value)) then
          Again := Written(ValueOf(FStatement.Selected[Named].Value), nil);
      end
      else if Sorted.Kind = hnInteger then
      begin
        { the object itself: its key }
        One := 't0.' + Main.Plan.Key.Column;
        Again := One;
      end
      else
      begin
        Piece := SortedOf(Sorted);
        if Piece.IsValue then
          raise Stop('hql-type', Piece.Position, '«order by»', KindWord(Piece.Kind));
        One := Piece.Sql;
        { an object that is selected too: its key as it is there (with "distinct" it has to be) }
        if Piece.ObjectTable <> nil then
          for Inner := 0 to FColumns.Count - 1 do
            if FColumns[Inner].ObjectTable = Piece.ObjectTable then
              One := FColumns[Inner].KeyName;
        if Entities and FStatement.Distinct then
        begin
          NeedOneForEach(Sorted, Piece.Sql);
          { with distinct a database wants what orders the rows among what is selected }
          Extra := Extra + ', ' + Piece.Sql + ' as ord_' + IntToStr(Index);
          One := 'ord_' + IntToStr(Index);
          Again := One;
        end
        else if (FDialect = odMysql) and (FStatement.Orders[Index].Nulls <> hoNullsAsDatabase) then
          { translated again: what it binds needs parameters of its own }
          Again := SortedOf(Sorted).Sql;
      end;
      if Order <> '' then
        Order := Order + ', ';
      Order := Order + OrderedBy(FStatement.Orders[Index], One, Again);
    end;
    { the key last: rows that are equal for the order asked always come in the same sequence }
    if Entities and (Grouping = '') then
    begin
      if Order <> '' then
        Order := Order + ', ';
      Order := Order + 't0.' + Main.Plan.Key.Column;
    end;
    if GivesOneObject() and (Grouping = '') then
    begin
      { the same for one object of another class: the rows in the order of the class of the query, and for each
        of them the objects by their key }
      if not FStatement.Distinct then
      begin
        if Order <> '' then
          Order := Order + ', ';
        Order := Order + 't0.' + Main.Plan.Key.Column;
      end;
      if FStatement.Distinct or (FColumns[0].ObjectTable <> Main) then
      begin
        if Order <> '' then
          Order := Order + ', ';
        Order := Order + FColumns[0].KeyName;
      end;
    end;
    if Order <> '' then
      Order := ' order by ' + Order;
  end;
  From := ' from ' + Main.Plan.Table + ' t0';
  for Index := 1 to FTables.Count - 1 do
    From := From + FTables[Index].JoinSql;
  if Counting and not Wrapped and FStatement.Distinct then
    Exit('select count(distinct t0.' + Main.Plan.Key.Column + ') as row_count' + From + Conditions);
  if Counting and not Wrapped then
    Exit('select count(*) as row_count' + From + Conditions);
  if Entities then
  begin
    Selected := OrmSelectList(Main.Plan, 't0.', '');
    for Index := 1 to FTables.Count - 1 do
    begin
      Table := FTables[Index];
      if Table.Fetched then
        Selected := Selected + ', ' + OrmSelectList(Table.Plan, Table.Alias + '.', Table.Alias + '_');
    end;
  end;
  if FStatement.Distinct then
    Selected := 'distinct ' + Selected;
  Result := 'select ' + Selected + Extra + From + Conditions + Grouping + Order;
  { rows put together by "group by" or "distinct" are counted as they come out }
  if Counting then
    Result := 'select count(*) as row_count from (' + Result + ') counted';
end;

function TOrmHql.GivesOneObject: Boolean;
begin
  Result := (FColumns.Count = 1) and (FColumns[0].ObjectTable <> nil);
end;

function TOrmHql.FilterSql: string;
var
  Start: string;
begin
  if FStatement.Selected.Count > 0 then
    raise OrmFault('where-refused', ['select']);
  if FStatement.Members.Count > 0 then
    raise OrmFault('where-refused', [FStatement.Operators[0]]);
  if (FStatement.Limit <> nil) or (FStatement.Offset <> nil) then
    raise OrmFault('where-refused', ['limit']);
  FChecking := True;
  FFilter := True;
  try
    Result := Translated(True);
  finally
    FChecking := False;
    FFilter := False;
  end;
  if FTables.Count > 1 then
    raise OrmFault('where-own', []);
  Start := 'select count(*) as row_count from ' + FPlan.Table + ' t0 where ';
  Result := Replaced(Copy(Result, Length(Start), Length(Result) - Length(Start)), 't0.', '{alias}.');
end;

procedure TOrmHql.Check;
begin
  if LowerCase(FStatement.EntityName) <> LowerCase(FPlan.TypeName) then
    raise OrmFault('hql-wrong-class', [FTitle, FStatement.EntityName, FPlan.TypeName]);
  { classes, properties and types do not change until the mappings do: found right once, a
    statement is not translated again just to be checked }
  if (FDao <> nil) and (FStatement.CheckedFor = OrmMappingGeneration() + 1) then
    Exit;
  FChecking := True;
  try
    if FStatement.Action = haSelect then
      Translated(False)
    else
      ChangeSql();
  finally
    FChecking := False;
  end;
  if FDao <> nil then
    FStatement.CheckedFor := OrmMappingGeneration() + 1;
end;

function TOrmHql.RowNumberOf(Node: THqlNode; Asked: Int64; const Clause: string): Int64;
var
  Item: TOrmBound;
begin
  if Asked >= 0 then
    Exit(Asked);
  if Node = nil then
    Exit(-1);
  if Node.Kind = hnInteger then
    Exit(Node.IntValue);
  Item := Given(Node.Text);
  if Item = nil then
    raise OrmFault('hql-param-missing', [Node.Text]);
  if Item.IsList() then
    raise Stop('hql-list-param', Node.Position, Node.Text, '');
  if Item.Kind <> okInteger then
    raise Stop('hql-type', Node.Position, '«' + Clause + '»', KindWord(Item.Kind));
  if Item.Value.IntValue < 0 then
    raise OrmFault('negative-range', [FTitle]);
  Result := Item.Value.IntValue;
end;

procedure TOrmHql.RowsWanted(out Offset, Limit: Int64);
begin
  Limit := RowNumberOf(FStatement.Limit, FMax, 'limit');
  Offset := RowNumberOf(FStatement.Offset, FFirst, 'offset');
  if Offset < 0 then
    Offset := 0;
  { the databases have no «offset» without a «limit» that is the same for all }
  if (Limit < 0) and (Offset > 0) then
    Limit := 4611686018427387904;
end;

procedure TOrmHql.Rows(Into: TList<TOrmRow>);
var
  Sql: string;
  Offset, Limit: Int64;
begin
  NeedReading();
  if IsEntityQuery() then
    raise OrmFault('hql-not-values', [FTitle]);
  Sql := Translated(False);
  RowsWanted(Offset, Limit);
  FDao.ReadValues(Sql, FBound, FColumns, FNames, Offset, Limit, Into);
end;

function TOrmHql.FirstRow: TOrmRow;
var
  Found: TList<TOrmRow>;
  Sql: string;
  Offset, Limit: Int64;
begin
  Result := nil;
  NeedReading();
  if IsEntityQuery() then
    raise OrmFault('hql-not-values', [FTitle]);
  Found := TList<TOrmRow>.Create();
  Sql := Translated(False);
  RowsWanted(Offset, Limit);
  if Limit = 0 then
    Exit;
  FDao.ReadValues(Sql, FBound, FColumns, FNames, Offset, 1, Found);
  if Found.Count > 0 then
    Result := Found[0];
end;

procedure TOrmHql.ReadLists(Found: TList<TObject>);
var
  Index, Inner: Int;
begin
  { the first call reads the list for all the objects of this search that lack it; the others find it done }
  for Index := 0 to FListFetches.Count - 1 do
    for Inner := 0 to Found.Count - 1 do
      if Found[Inner] <> nil then
        FDao.Need(Found[Inner], FListFetches[Index]);
end;

procedure TOrmHql.List(Into: TList<TObject>);
var
  Sql: string;
  Found: TList<TObject>;
  Index: Int;
  Offset, Limit: Int64;
  Read: TList<TOrmRow>;
begin
  Sql := Translated(False);
  if not IsEntityQuery() then
  begin
    { one object of another class: the rows hold nothing else }
    if not GivesOneObject() then
      raise OrmFault('hql-not-entities', [FTitle]);
    Read := TList<TOrmRow>.Create();
    RowsWanted(Offset, Limit);
    FDao.ReadValues(Sql, FBound, FColumns, FNames, Offset, Limit, Read);
    for Index := 0 to Read.Count - 1 do
      Into.Add(Read[Index].AsObject(0));
    Exit;
  end;
  Found := TList<TObject>.Create();
  RowsWanted(Offset, Limit);
  FDao.ReadComposed(Sql, FBound, Fetches(), FTables[0].MayMiss, Offset, Limit, Found);
  ReadLists(Found);
  for Index := 0 to Found.Count - 1 do
    Into.Add(Found[Index]);
end;

function TOrmHql.First: TObject;
var
  Found: TList<TObject>;
  Sql: string;
  Offset, Limit: Int64;
  Read: TList<TOrmRow>;
begin
  Result := nil;
  Sql := Translated(False);
  if not IsEntityQuery() then
  begin
    if not GivesOneObject() then
      raise OrmFault('hql-not-entities', [FTitle]);
    Read := TList<TOrmRow>.Create();
    RowsWanted(Offset, Limit);
    if Limit <> 0 then
      FDao.ReadValues(Sql, FBound, FColumns, FNames, Offset, 1, Read);
    if Read.Count > 0 then
      Result := Read[0].AsObject(0);
    Exit;
  end;
  Found := TList<TObject>.Create();
  RowsWanted(Offset, Limit);
  if Limit = 0 then
    Exit;
  FDao.ReadComposed(Sql, FBound, Fetches(), FTables[0].MayMiss, Offset, 1, Found);
  ReadLists(Found);
  if Found.Count > 0 then
    Result := Found[0];
end;

function TOrmHql.Count: Int64;
var
  Sql: string;
begin
  Sql := Translated(True);
  Result := FDao.CountComposed(Sql, FBound);
end;

procedure TOrmDao.FindFiltered(Example: TOrmExample; Into: TList<TObject>);
begin
  Search(Example, '', False, 0, -1, Into, False);
end;

procedure TOrmDao.FindSome(Example: TOrmExample; Offset, Limit: Int64; Into: TList<TObject>);
begin
  if (Offset < 0) or (Limit < 0) then
    raise OrmFault('negative-range', [Title()]);
  Search(Example, '', False, Offset, Limit, Into, False);
end;

function TOrmDao.FindFirst(Example: TOrmExample; Target: TObject): Boolean;
var
  Found: TList<TObject>;
  Index: Int;
  Link: TOrmLink;
begin
  NeedSameClass(Target, 'FindFirst');
  Found := TList<TObject>.Create();
  Search(Example, '', False, 0, 1, Found, False);
  Result := Found.Count > 0;
  if not Result then
    Exit;
  for Index := 0 to Plan().Columns.Count - 1 do
    OrmStore(Target, Plan().Columns[Index].Prop, OrmLoad(Found[0], Plan().Columns[Index].Prop));
  { what was fetched with the row goes with it }
  if Example <> nil then
    for Index := 0 to Example.Fetches().Count - 1 do
    begin
      Link := LinkFor(Example.Fetches()[Index], 'Fetch', False);
      OrmClassNamed(Plan().TypeName).SetChild(Target, Link.Nested.LowerName,
        OrmClassNamed(Plan().TypeName).Child(Found[0], Link.Nested.LowerName));
    end;
end;

function TOrmDao.CountFiltered(Example: TOrmExample): Int64;
begin
  Result := CountSorted(Example, '');
end;

function TOrmDao.CountSorted(Example: TOrmExample; const FirstProperty: string): Int64;
var
  Bound: TList<TOrmBound>;
  Index: Int;
  Query: TOrmQuery;
  Conditions: string;
begin
  Result := 0;
  Bound := TList<TOrmBound>.Create();
  Query := QueryFor(Example, FirstProperty);
  Conditions := WhereOf(Query, Example, Bound);
  JoinForOrder(Query, FirstProperty);
  try
    PrepareSql(Db(), Plan().Database, 'select count(*) as row_count' + FromOf(Query) + Conditions);
    for Index := 0 to Bound.Count - 1 do
      BindValue(Bound[Index].Param, Bound[Index].Kind, Bound[Index].Value, Bound[Index].What);
    Result := Db().FieldInt('row_count');
  except
    on E: Exception do
    begin
      Db().Translate(E);
      raise;
    end;
  end;
end;

procedure TOrmDao.CountBy(Example: TOrmExample; const PropertyName: string; Into: TList<TOrmCount>);
var
  Bound: TList<TOrmBound>;
  Index: Int;
  Query: TOrmQuery;
  Conditions: string;
  Target: TOrmTarget;
  Row: TOrmCount;
begin
  Bound := TList<TOrmBound>.Create();
  Query := QueryFor(Example, PropertyName);
  Conditions := WhereOf(Query, Example, Bound);
  JoinForOrder(Query, '');
  Target := TargetFor(Query, PropertyName, OrmFaultText('word-group', ['']), ouGroup);
  try
    { the rows without a value first, on every database }
    PrepareSql(Db(), Plan().Database, 'select ' + Target.SqlName + ' as group_value, count(*) as row_count' + FromOf(Query) + Conditions
      + ' group by ' + Target.SqlName + ' order by case when ' + Target.SqlName + ' is null then 0 else 1 end, ' + Target.SqlName);
    for Index := 0 to Bound.Count - 1 do
      BindValue(Bound[Index].Param, Bound[Index].Kind, Bound[Index].Value, Bound[Index].What);
    while not Db().EOF() do
    begin
      Row := TOrmCount.Create();
      Row.Kind := Target.Column.Prop.Kind;
      Row.IsNull := not ReadColumn(Db(), 'group_value', Target.Column, Row.Value);
      Row.Count := Db().FieldInt('row_count');
      Into.Add(Row);
      Db().Next();
    end;
  except
    on E: Exception do
    begin
      Db().Translate(E);
      raise;
    end;
  end;
end;

function TOrmDao.Aggregate(Example: TOrmExample; const PropertyName, Operation, What: string; Kind: TOrmKind; out Value: TOrmValue): Boolean;
var
  Bound: TList<TOrmBound>;
  Index: Int;
  Query: TOrmQuery;
  Conditions: string;
  Target: TOrmTarget;
begin
  Result := False;
  Bound := TList<TOrmBound>.Create();
  Query := QueryFor(Example, PropertyName);
  Conditions := WhereOf(Query, Example, Bound);
  JoinForOrder(Query, '');
  Target := TargetFor(Query, PropertyName, What, ouSum);
  if (Target.Column.Prop.Kind <> okInteger) and ((Kind = okInteger) or (Target.Column.Prop.Kind <> okFloat)) then
    raise OrmFault('sum-not-number', [Title(), What, Target.Column.Prop.Name, Target.TypeName]);
  try
    PrepareSql(Db(), Plan().Database, 'select ' + Operation + '(' + Target.SqlName + ') as row_value' + FromOf(Query) + Conditions);
    for Index := 0 to Bound.Count - 1 do
      BindValue(Bound[Index].Param, Bound[Index].Kind, Bound[Index].Value, Bound[Index].What);
    if not Db().EOF() then
      Result := Db().Read('row_value', Kind, Value);
  except
    on E: Exception do
    begin
      Db().Translate(E);
      raise;
    end;
  end;
end;

function TOrmDao.SumOf(Example: TOrmExample; const PropertyName: string): Int64;
var
  Value: TOrmValue;
begin
  Result := 0;
  if Aggregate(Example, PropertyName, 'sum', 'SumOf', okInteger, Value) then
    Result := Value.IntValue;
end;

function TOrmDao.SumFloatOf(Example: TOrmExample; const PropertyName: string): Float64;
var
  Value: TOrmValue;
begin
  Result := 0;
  if Aggregate(Example, PropertyName, 'sum', 'SumFloatOf', okFloat, Value) then
    Result := Value.FloatValue;
end;

procedure TOrmDao.FindSorted(Example: TOrmExample; const FirstProperty: string; FirstDescending: Boolean; Offset, Limit: Int64;
  Into: TList<TObject>);
begin
  Search(Example, FirstProperty, FirstDescending, Offset, Limit, Into, False);
end;

{ ---------- TOrmExample ---------- }

constructor TOrmExample.Create(Sample: TObject);
begin
  FSample := Sample;
  FExcluded := TList<String>.Create();
  FCriteria := TList<TOrmCriterion>.Create();
  FOrders := TList<TOrmOrder>.Create();
  FFetches := TList<String>.Create();
  FLeftJoins := TList<String>.Create();
  FGroups := TList<TOrmExample>.Create();
end;

function TOrmExample.Fetch(const LinkName: string): TOrmExample;
begin
  FFetches.Add(LinkName);
  Result := Self;
end;

function TOrmExample.Fetches: TList<String>;
begin
  Result := FFetches;
end;

function TOrmExample.LeftJoin(const LinkPath: string): TOrmExample;
begin
  FLeftJoins.Add(LinkPath);
  Result := Self;
end;

function TOrmExample.LeftJoins: TList<String>;
begin
  Result := FLeftJoins;
end;

function TOrmExample.AnyOf(Alternatives: TOrmExample): TOrmExample;
begin
  if Alternatives <> nil then
    FGroups.Add(Alternatives);
  Result := Self;
end;

function TOrmExample.Groups: TList<TOrmExample>;
begin
  Result := FGroups;
end;

function TOrmExample.NamesLinks: Boolean;
var
  Index: Int;
begin
  Result := False;
  for Index := 0 to FCriteria.Count - 1 do
    if Pos('.', FCriteria[Index].PropertyName) >= 0 then
      Result := True;
  for Index := 0 to FGroups.Count - 1 do
    if FGroups[Index].NamesLinks() then
      Result := True;
end;

function TOrmCount.Text: string;
begin
  Result := '';
  if IsNull then
    Exit;
  case Kind of
    okInteger, okBoolean: Result := IntToStr(Value.IntValue);
    okFloat: Result := FloatToStr(Value.FloatValue);
    okText: Result := Value.Text;
    okDate: Result := Value.Date.ToString();
    okTime: Result := Value.Time.ToString();
    okDateTime: Result := Value.DateTime.ToString();
  end;
end;

function TOrmExample.Contains: TOrmExample;
begin
  FContains := True;
  FStartsWith := False;
  Result := Self;
end;

function TOrmExample.StartsWith: TOrmExample;
begin
  FStartsWith := True;
  FContains := False;
  Result := Self;
end;

function TOrmExample.IgnoreCase: TOrmExample;
begin
  FIgnoreCase := True;
  Result := Self;
end;

function TOrmExample.Exclude(const PropertyName: string): TOrmExample;
begin
  FExcluded.Add(LowerCase(PropertyName));
  Result := Self;
end;

function TOrmExample.Add(const PropertyName: string; Compare: TOrmCompare; Kind: TOrmKind; const Value: TOrmValue): TOrmExample;
var
  Criterion: TOrmCriterion;
begin
  Criterion := TOrmCriterion.Create();
  Criterion.PropertyName := PropertyName;
  Criterion.Compare := Compare;
  Criterion.Kind := Kind;
  Criterion.Value := Value;
  FCriteria.Add(Criterion);
  Result := Self;
end;

function TOrmExample.WhereInteger(const PropertyName: string; Compare: TOrmCompare; Value: Int64): TOrmExample;
begin
  Result := Add(PropertyName, Compare, okInteger, OrmInteger(Value));
end;

function TOrmExample.WhereText(const PropertyName: string; Compare: TOrmCompare; const Value: string): TOrmExample;
begin
  Result := Add(PropertyName, Compare, okText, OrmText(Value));
end;

function TOrmExample.WhereFloat(const PropertyName: string; Compare: TOrmCompare; Value: Float64): TOrmExample;
begin
  Result := Add(PropertyName, Compare, okFloat, OrmFloat(Value));
end;

function TOrmExample.WhereBoolean(const PropertyName: string; Value: Boolean): TOrmExample;
begin
  Result := Add(PropertyName, ocEqual, okBoolean, OrmBoolean(Value));
end;

function TOrmExample.WhereDate(const PropertyName: string; Compare: TOrmCompare; const Value: TDate): TOrmExample;
begin
  Result := Add(PropertyName, Compare, okDate, OrmDate(Value));
end;

function TOrmExample.WhereDateTime(const PropertyName: string; Compare: TOrmCompare; const Value: TDateTime): TOrmExample;
begin
  Result := Add(PropertyName, Compare, okDateTime, OrmDateTime(Value));
end;

function TOrmExample.WhereNull(const PropertyName: string): TOrmExample;
begin
  Result := Add(PropertyName, ocIsNull, okOther, OrmInteger(0));
end;

function TOrmExample.WhereNotNull(const PropertyName: string): TOrmExample;
begin
  Result := Add(PropertyName, ocIsNotNull, okOther, OrmInteger(0));
end;

function TOrmExample.OrderBy(const PropertyName: string): TOrmExample;
var
  Order: TOrmOrder;
begin
  Order := TOrmOrder.Create();
  Order.PropertyName := PropertyName;
  Order.Descending := False;
  FOrders.Add(Order);
  Result := Self;
end;

function TOrmExample.OrderByDescending(const PropertyName: string): TOrmExample;
begin
  Result := OrderBy(PropertyName);
  FOrders[FOrders.Count - 1].Descending := True;
end;

function TOrmExample.Sample: TObject;
begin
  Result := FSample;
end;

function TOrmExample.IsContains: Boolean;
begin
  Result := FContains;
end;

function TOrmExample.IsStartsWith: Boolean;
begin
  Result := FStartsWith;
end;

function TOrmExample.IsIgnoreCase: Boolean;
begin
  Result := FIgnoreCase;
end;

function TOrmExample.IsExcluded(const PropertyName: string): Boolean;
begin
  Result := FExcluded.IndexOf(LowerCase(PropertyName)) >= 0;
end;

function TOrmExample.Criteria: TList<TOrmCriterion>;
begin
  Result := FCriteria;
end;

function TOrmExample.Orders: TList<TOrmOrder>;
begin
  Result := FOrders;
end;

procedure TOrmDao.Fill(Target: TObject);
begin
  FillWith(Plan(), Target);
end;

procedure TOrmDao.FillWith(Source: TOrmPlan; Target: TObject);
var
  Index: Int;
  Value: TOrmValue;
begin
  for Index := 0 to Source.Columns.Count - 1 do
    if ReadColumn(Db(), Source.Columns[Index].Column, Source.Columns[Index], Value) then
      OrmStore(Target, Source.Columns[Index].Prop, Value);
end;

function TOrmDao.LinkFor(const PropertyName, What: string; IsList: Boolean): TOrmLink;
begin
  Result := Plan().LinkOf(PropertyName);
  if (Result = nil) or (Result.IsList <> IsList) then
  begin
    if IsList then
      raise OrmFault('no-list-declared', [Title(), What, Plan().TypeName, PropertyName])
    else
      raise OrmFault('no-reference-declared', [Title(), What, Plan().TypeName, PropertyName]);
  end;
end;

const
  { how many keys in an "in (…)": below the limits of every database, and the statement stays short }
  KeysPerRead = 200;

{ The rows of the linked class whose column Match has one of the values of Keys, added to Into. }
procedure TOrmDao.ReadRelated(Related: TOrmPlan; RelatedClass: TOrmClass; Match: TOrmColumn; Keys: TList<String>;
  const Order: string; Into: TList<TObject>);
var
  Start, Index, Last: Int;
  Marks: string;
  Row: TObject;
begin
  Start := 0;
  while Start < Keys.Count do
  begin
    Last := Start + KeysPerRead - 1;
    if Last > Keys.Count - 1 then
      Last := Keys.Count - 1;
    Marks := '';
    for Index := Start to Last do
    begin
      if Index > Start then
        Marks := Marks + ', ';
      Marks := Marks + ':k' + IntToStr(Index - Start);
    end;
    try
      PrepareSql(Db(), Related.Database, 'select ' + OrmSelectList(Related, '', '') + ' from ' + Related.Table + ' where ' + Match.Column
        + ' in (' + Marks + ')' + OrmAndFilter(Related, '') + ' order by ' + Order);
      for Index := Start to Last do
        BindKey(Db(), 'k' + IntToStr(Index - Start), Match, Keys[Index]);
      while not Db().EOF() do
      begin
        Row := RelatedClass.NewObject();
        FillWith(Related, Row);
        Into.Add(Row);
        Db().Next();
      end;
    except
      on E: Exception do
      begin
        Db().Translate(E);
        raise;
      end;
    end;
    Start := Last + 1;
  end;
end;

{ The rows of Related that the table in the middle gives to the owners in Keys: each row once for
  every owner it goes with, and that owner's key beside it. }
procedure TOrmDao.ReadThrough(Related: TOrmPlan; RelatedClass: TOrmClass; Link: TOrmLink; Keys: TList<String>;
  Into: TList<TObject>; Owners: TList<String>);
var
  Start, Index, Last: Int;
  Marks, Selected, Order: string;
  Row: TObject;
  OwnerValue: TOrmValue;
begin
  Selected := OrmSelectList(Related, 'r.', '');
  Order := 'r.' + Related.Key.Column;
  if Link.OrderBy <> '' then
    Order := OrmColumnSql(Related.ColumnOf(Link.OrderBy), 'r.') + ', ' + Order;
  Start := 0;
  while Start < Keys.Count do
  begin
    Last := Start + KeysPerRead - 1;
    if Last > Keys.Count - 1 then
      Last := Keys.Count - 1;
    Marks := '';
    for Index := Start to Last do
    begin
      if Index > Start then
        Marks := Marks + ', ';
      Marks := Marks + ':k' + IntToStr(Index - Start);
    end;
    try
      PrepareSql(Db(), Related.Database, 'select ' + Selected + ', j.' + Link.OwnColumn + ' as link_owner from ' + Related.Table
        + ' r join ' + Link.Through + ' j on j.' + Link.OtherColumn + ' = r.' + Related.Key.Column + ' where j.' + Link.OwnColumn
        + ' in (' + Marks + ')' + OrmAndFilter(Related, 'r.') + ' order by ' + Order);
      for Index := Start to Last do
        BindKey(Db(), 'k' + IntToStr(Index - Start), Plan().Key, Keys[Index]);
      while not Db().EOF() do
      begin
        Row := RelatedClass.NewObject();
        FillWith(Related, Row);
        Into.Add(Row);
        if Db().Read('link_owner', Plan().Key.Prop.Kind, OwnerValue) then
          Owners.Add(OrmKeyText(Plan().Key.Prop.Kind, OwnerValue))
        else
          Owners.Add('');
        Db().Next();
      end;
    except
      on E: Exception do
      begin
        Db().Translate(E);
        raise;
      end;
    end;
    Start := Last + 1;
  end;
end;

{ A copy: a new object with the same columns. }
function CopyOf(Related: TOrmPlan; RelatedClass: TOrmClass; Source: TObject): TObject;
var
  Index: Int;
begin
  Result := RelatedClass.NewObject();
  for Index := 0 to Related.Columns.Count - 1 do
    OrmStore(Result, Related.Columns[Index].Prop, OrmLoad(Source, Related.Columns[Index].Prop));
end;

procedure TOrmDao.LoadReferences(Entities: TList<TObject>; const PropertyName: string);
var
  Link: TOrmLink;
  Related: TOrmPlan;
  RelatedClass, OwnClass: TOrmClass;
  Keys: TList<String>;
  Rows: TList<TObject>;
  ByKey: TOrderedDictionary<string, TObject>;
  Used: TOrderedDictionary<string, Boolean>;
  Index: Int;
  Wanted: string;
  Found: TObject;
  Seen, Given: Boolean;
begin
  Link := LinkFor(PropertyName, 'LoadReference', False);
  OrmCheckLinks(Plan());
  Related := RelatedPlan(Plan(), Link, RelatedClass);
  OwnClass := OrmClassNamed(Plan().TypeName);
  Keys := TList<String>.Create();
  Used := TOrderedDictionary<string, Boolean>.Create();
  for Index := 0 to Entities.Count - 1 do
  begin
    NeedSameClass(Entities[Index], 'LoadReference');
    Wanted := OrmKeyOf(Entities[Index], Plan().ColumnOf(Link.By));
    if (Wanted <> '') and not Used.TryGetValue(Wanted, Seen) then
    begin
      Used[Wanted] := True;
      Keys.Add(Wanted);
    end;
  end;
  Rows := TList<TObject>.Create();
  ReadRelated(Related, RelatedClass, Related.Key, Keys, Related.Key.Column, Rows);
  ByKey := TOrderedDictionary<string, TObject>.Create();
  for Index := 0 to Rows.Count - 1 do
    ByKey[OrmKeyOf(Rows[Index], Related.Key)] := Rows[Index];
  Used := TOrderedDictionary<string, Boolean>.Create();
  for Index := 0 to Entities.Count - 1 do
  begin
    Wanted := OrmKeyOf(Entities[Index], Plan().ColumnOf(Link.By));
    Found := nil;
    if (Wanted = '') or not ByKey.TryGetValue(Wanted, Found) then
      Continue;
    Given := Used.TryGetValue(Wanted, Seen);
    if IsFollowed(Entities[Index]) then
    begin
      { a managed object receives the linked object the session manages: the same one for all }
      if Given and (Self.Entities().Find(Related.TypeName, Wanted) = nil) then
        Found := CopyOf(Related, RelatedClass, Found);
      Found := Adopt(Related, Found);
    end
    else if Given then
      { among detached objects the first receives the object read, the others a copy: none
        shares an object with another }
      Found := CopyOf(Related, RelatedClass, Found);
    Used[Wanted] := True;
    OwnClass.SetChild(Entities[Index], Link.Nested.LowerName, Found);
  end;
end;

function TOrmDao.Need(Entity: TObject; const PropertyName: string): Int;
var
  Found, Other: TOrmTracked;
  Link: TOrmLink;
  LinkName: string;
  OwnClass: TOrmClass;
  Wanted: TList<TObject>;
  Marked: TList<TOrmTracked>;
  Index: Int;

  { True if the object already has the link: loaded here, loaded by hand, or filled by the program. }
  function Has(Candidate: TOrmTracked): Boolean;
  var
    Keys: TList<String>;
  begin
    Keys := nil;
    if Candidate.Needed.IndexOf(LinkName) >= 0 then
      Exit(True);
    if Link.IsList then
      Result := Candidate.Known.TryGetValue(LinkName, Keys) or (OwnClass.ItemCount(Candidate.Entity, LinkName) > 0)
    else
      Result := OwnClass.Child(Candidate.Entity, LinkName) <> nil;
  end;

begin
  NeedFollowed(Entity, 'Need');
  Link := Plan().LinkOf(PropertyName);
  if Link = nil then
    Link := LinkFor(PropertyName, 'Need', False);
  LinkName := Link.Nested.LowerName;
  OwnClass := OrmClassNamed(Plan().TypeName);
  Found := Entities().Find(Plan().TypeName, KeyOf(Entity));
  Result := 0;
  if Has(Found) then
    Exit;
  Wanted := TList<TObject>.Create();
  Marked := TList<TOrmTracked>.Create();
  Wanted.Add(Found.Entity);
  Marked.Add(Found);
  if Found.Batch <> nil then
    for Index := 0 to Found.Batch.Count - 1 do
    begin
      Other := Entities().Find(Plan().TypeName, Found.Batch[Index]);
      if (Other = nil) or (Other = Found) or Other.Gone or Other.Removed or Has(Other) then
        Continue;
      Wanted.Add(Other.Entity);
      Marked.Add(Other);
    end;
  if Link.IsList then
    LoadChildrenOf(Wanted, PropertyName)
  else
    LoadReferences(Wanted, PropertyName);
  for Index := 0 to Marked.Count - 1 do
    Marked[Index].Needed.Add(LinkName);
  Result := Wanted.Count;
end;

function TOrmDao.LoadReference(Entity: TObject; const PropertyName: string): Boolean;
var
  One: TList<TObject>;
  Link: TOrmLink;
begin
  NeedSameClass(Entity, 'LoadReference');
  Link := LinkFor(PropertyName, 'LoadReference', False);
  One := TList<TObject>.Create();
  One.Add(Entity);
  { to tell whether it was found: the property is cleared first }
  OrmClassNamed(Plan().TypeName).SetChild(Entity, Link.Nested.LowerName, nil);
  LoadReferences(One, PropertyName);
  Result := OrmClassNamed(Plan().TypeName).Child(Entity, Link.Nested.LowerName) <> nil;
end;

procedure TOrmDao.LoadChildrenOf(Entities: TList<TObject>; const PropertyName: string);
var
  Link: TOrmLink;
  Related: TOrmPlan;
  RelatedClass, OwnClass: TOrmClass;
  Match: TOrmColumn;
  Keys: TList<String>;
  Rows: TList<TObject>;
  RowOwners: TList<String>;
  Owners: TOrderedDictionary<string, TList<TObject>>;
  Same: TList<TObject>;
  Index, Position: Int;
  Own: string;
  Order: string;
  Child: TObject;
  Given: Boolean;
begin
  Link := LinkFor(PropertyName, 'LoadChildren', True);
  OrmCheckLinks(Plan());
  Related := RelatedPlan(Plan(), Link, RelatedClass);
  OwnClass := OrmClassNamed(Plan().TypeName);
  Match := Related.ColumnOf(Link.By);
  Keys := TList<String>.Create();
  Owners := TOrderedDictionary<string, TList<TObject>>.Create();
  for Index := 0 to Entities.Count - 1 do
  begin
    NeedSameClass(Entities[Index], 'LoadChildren');
    if OwnClass.ItemCount(Entities[Index], Link.Nested.LowerName) > 0 then
      raise OrmFault('list-not-empty', [Title(), Link.Nested.Name, Plan().TypeName]);
    Own := KeyOf(Entities[Index]);
    if Own = '' then
      Continue;
    Same := nil;
    if not Owners.TryGetValue(Own, Same) then
    begin
      Same := TList<TObject>.Create();
      Owners[Own] := Same;
      Keys.Add(Own);
    end;
    Same.Add(Entities[Index]);
  end;
  Order := Related.Key.Column;
  if Link.OrderBy <> '' then
    Order := OrmColumnSql(Related.ColumnOf(Link.OrderBy), '') + ', ' + Order;
  Rows := TList<TObject>.Create();
  RowOwners := TList<String>.Create();
  if Link.Through <> '' then
    { many to many: the owner of each row is said by the table in the middle }
    ReadThrough(Related, RelatedClass, Link, Keys, Rows, RowOwners)
  else
  begin
    ReadRelated(Related, RelatedClass, Match, Keys, Order, Rows);
    for Index := 0 to Rows.Count - 1 do
      RowOwners.Add(OrmKeyOf(Rows[Index], Match));
  end;
  for Index := 0 to Rows.Count - 1 do
  begin
    Same := nil;
    if not Owners.TryGetValue(RowOwners[Index], Same) then
      Continue;
    Given := False;
    for Position := 0 to Same.Count - 1 do
    begin
      Child := Rows[Index];
      if IsFollowed(Same[Position]) then
      begin
        { the list of a managed object receives the objects the session manages }
        if Given and (Self.Entities().Find(Related.TypeName, OrmKeyOf(Child, Related.Key)) = nil) then
          Child := CopyOf(Related, RelatedClass, Child);
        Child := Adopt(Related, Child);
      end
      else if Given then
        Child := CopyOf(Related, RelatedClass, Child);
      Given := True;
      OwnClass.AddItem(Same[Position], Link.Nested.LowerName, Child);
    end;
  end;
  { from here on the session knows what is in the database for the lists of its objects }
  for Index := 0 to Entities.Count - 1 do
    if IsFollowed(Entities[Index]) then
    begin
      Keys := TList<String>.Create();
      for Position := 0 to OwnClass.ItemCount(Entities[Index], Link.Nested.LowerName) - 1 do
        Keys.Add(OrmKeyOf(OwnClass.Item(Entities[Index], Link.Nested.LowerName, Position), Related.Key));
      Self.Entities().KnowList(Self.Entities().Find(Plan().TypeName, KeyOf(Entities[Index])), Link.Nested.LowerName, Keys);
    end;
end;

function TOrmDao.LoadChildren(Entity: TObject; const PropertyName: string): Int;
var
  One: TList<TObject>;
begin
  NeedSameClass(Entity, 'LoadChildren');
  One := TList<TObject>.Create();
  One.Add(Entity);
  LoadChildrenOf(One, PropertyName);
  Result := OrmClassNamed(Plan().TypeName).ItemCount(Entity, LinkFor(PropertyName, 'LoadChildren', True).Nested.LowerName);
end;

{ ---------- the entity session ---------- }

constructor TOrmIdentityMap.Create;
begin
  FByKey := TOrderedDictionary<string, TOrmTracked>.Create();
  FAll := TList<TOrmTracked>.Create();
  FCount := 0;
  FFormulaValues := TDictionary<string, TOrmBound>.Create();
  FLoose := TOrderedDictionary<string, TOrmTracked>.Create();
end;

procedure TOrmIdentityMap.SetFormulaValue(const Name: string; Kind: TOrmKind; const Value: TOrmValue);
var
  Given: TOrmBound;
begin
  Given := TOrmBound.Create();
  Given.Param := LowerCase(Name);
  Given.What := 'formula ' + Name;
  Given.Kind := Kind;
  Given.Value := Value;
  FFormulaValues[LowerCase(Name)] := Given;
end;

function TOrmIdentityMap.FormulaValue(const Name: string): TOrmBound;
begin
  Result := nil;
  if not FFormulaValues.TryGetValue(LowerCase(Name), Result) then
    Result := nil;
end;

function TOrmIdentityMap.NameOf(const TypeName, Key: string): string;
begin
  Result := LowerCase(TypeName) + '#' + Key;
end;

function TOrmIdentityMap.Find(const TypeName, Key: string): TOrmTracked;
begin
  Result := nil;
  if not FByKey.TryGetValue(NameOf(TypeName, Key), Result) then
    Result := nil;
end;

function TOrmIdentityMap.Track(Plan: TOrmPlan; Entity: TObject; const Key: string): TOrmTracked;
begin
  if Find(Plan.TypeName, Key) = nil then
    FCount := FCount + 1;
  Result := TOrmTracked.Create();
  Result.Entity := Entity;
  Result.Plan := Plan;
  Result.Key := Key;
  Result.Removed := False;
  Result.Gone := False;
  Result.Known := TOrderedDictionary<string, TList<String>>.Create();
  Result.Needed := TList<String>.Create();
  Result.Batch := nil;
  Remember(Result);
  FByKey[NameOf(Plan.TypeName, Key)] := Result;
  FAll.Add(Result);
end;

procedure TOrmIdentityMap.Remember(Found: TOrmTracked);
var
  Index: Int;
begin
  if Found.Plan.Version <> nil then
    Found.ReadVersion := OrmLoad(Found.Entity, Found.Plan.Version.Prop).IntValue;
  { a read-only class is never written: there is nothing to compare with later (as in Hibernate,
    where a read-only entity keeps no snapshot) }
  Found.Snapshot := nil;
  if Found.Plan.ReadOnly then
    Exit;
  Found.Snapshot := TList<String>.Create();
  for Index := 0 to Found.Plan.Columns.Count - 1 do
    Found.Snapshot.Add(ValueText(Found.Plan.Columns[Index].Prop.Kind, OrmLoad(Found.Entity, Found.Plan.Columns[Index].Prop),
      Found.Plan.Columns[Index].Title));
end;

{ The columns of the plan (by position) whose value is no longer the remembered one. }
function TOrmIdentityMap.ChangedColumns(Found: TOrmTracked): TList<Int>;
var
  Index: Int;
begin
  Result := TList<Int>.Create();
  { a read-only class: what changes in the object is never written }
  if Found.Plan.ReadOnly then
    Exit;
  for Index := 0 to Found.Plan.Columns.Count - 1 do
  begin
    { the version is the session's business: a number written by hand in a managed object is ignored }
    if (Found.Plan.Columns[Index] = Found.Plan.Version) or (Found.Plan.Columns[Index].Formula <> '') then
      Continue;
    if ValueText(Found.Plan.Columns[Index].Prop.Kind, OrmLoad(Found.Entity, Found.Plan.Columns[Index].Prop),
        Found.Plan.Columns[Index].Title) <> Found.Snapshot[Index] then
      Result.Add(Index);
  end;
end;

procedure TOrmIdentityMap.WriteChanges(Db: TOrmDatabase; Found: TOrmTracked; Changed: TList<Int>);
var
  Position: Int;
  Pairs, Condition: string;
  Column: TOrmColumn;
  ReadVersion: Int64;
begin
  NeedWritable(Found.Plan, 'Flush');
  Pairs := '';
  ReadVersion := 0;
  for Position := 0 to Changed.Count - 1 do
  begin
    Column := Found.Plan.Columns[Changed[Position]];
    if Column = Found.Plan.Key then
      raise OrmFault('key-changed', [Found.Plan.TypeName, Found.Key]);
    if Column = Found.Plan.Version then
      Continue;
    if Pairs <> '' then
      Pairs := Pairs + ', ';
    Pairs := Pairs + Column.Column + ' = :p' + IntToStr(Changed[Position]);
  end;
  Condition := Found.Plan.Key.Column + ' = :k';
  if Found.Plan.Version <> nil then
  begin
    { the row is written only if it still has the version the session read, and takes the next one }
    ReadVersion := Found.ReadVersion;
    if Pairs <> '' then
      Pairs := Pairs + ', ';
    Pairs := Pairs + Found.Plan.Version.Column + ' = :vnext';
    Condition := Condition + ' and ' + Found.Plan.Version.Column + ' = :vread';
  end;
  PrepareSql(Db, Found.Plan.Database, 'update ' + Found.Plan.Table + ' set ' + Pairs + ' where ' + Condition);
  for Position := 0 to Changed.Count - 1 do
    if Found.Plan.Columns[Changed[Position]] <> Found.Plan.Version then
      BindColumn(Db, Found.Plan.TypeName, 'p' + IntToStr(Changed[Position]), Found.Entity, Found.Plan.Columns[Changed[Position]]);
  BindKey(Db, 'k', Found.Plan.Key, Found.Key);
  if Found.Plan.Version <> nil then
  begin
    Db.ParamInteger('vnext', ReadVersion + 1);
    Db.ParamInteger('vread', ReadVersion);
  end;
  if Db.Execute() = 0 then
  begin
    { MySQL says zero even when the values written are those already there: check whether the row exists }
    PrepareSql(Db, Found.Plan.Database, 'select ' + Found.Plan.Key.Column + ' from ' + Found.Plan.Table + ' where ' + Found.Plan.Key.Column + ' = :k');
    BindKey(Db, 'k', Found.Plan.Key, Found.Key);
    if Db.EOF() then
      Db.NotFound(OrmFaultText('row-gone', [Found.Plan.TypeName, Found.Plan.Key.Column, Found.Key]));
    { with a version a write always changes the row: zero means someone else wrote first }
    if Found.Plan.Version <> nil then
      Db.Stale(OrmFaultText('row-stale', [Found.Plan.TypeName, Found.Plan.Key.Column, Found.Key, IntToStr(ReadVersion)]));
  end;
  if Found.Plan.Version <> nil then
  begin
    OrmStore(Found.Entity, Found.Plan.Version.Prop, OrmInteger(ReadVersion + 1));
    Found.ReadVersion := ReadVersion + 1;
  end;
end;

{ The row goes only if it still has the version the session read; a row already gone is not an error. }
procedure TOrmIdentityMap.RemoveVersioned(Db: TOrmDatabase; Found: TOrmTracked);
var
  ReadVersion: Int64;
begin
  ReadVersion := Found.ReadVersion;
  PrepareSql(Db, Found.Plan.Database, 'delete from ' + Found.Plan.Table + ' where ' + Found.Plan.Key.Column + ' = :k and '
    + Found.Plan.Version.Column + ' = :vread');
  BindKey(Db, 'k', Found.Plan.Key, Found.Key);
  Db.ParamInteger('vread', ReadVersion);
  if Db.Execute() > 0 then
    Exit;
  PrepareSql(Db, Found.Plan.Database, 'select ' + Found.Plan.Key.Column + ' from ' + Found.Plan.Table + ' where ' + Found.Plan.Key.Column + ' = :k');
  BindKey(Db, 'k', Found.Plan.Key, Found.Key);
  if not Db.EOF() then
    Db.Stale(OrmFaultText('row-stale', [Found.Plan.TypeName, Found.Plan.Key.Column, Found.Key, IntToStr(ReadVersion)]));
end;

{ A text key is given by the program, so an object that has one may still have no row: true if the
  class has a text key, the session does not manage that row and the table does not have it. With
  a number key the question is not asked: a key that is there says the row is there. }
function TOrmIdentityMap.IsNewWithTextKey(Db: TOrmDatabase; Related: TOrmPlan; const Key: string): Boolean;
begin
  if (Related.Key.Prop.Kind <> okText) or (Find(Related.TypeName, Key) <> nil) then
    Exit(False);
  PrepareSql(Db, Related.Database, 'select ' + Related.Key.Column + ' from ' + Related.Table + ' where ' + Related.Key.Column + ' = :k');
  BindKey(Db, 'k', Related.Key, Key);
  Result := Db.EOF();
end;

procedure TOrmIdentityMap.KnowList(Found: TOrmTracked; const PropertyName: string; Keys: TList<String>);
begin
  Found.Known[LowerCase(PropertyName)] := Keys;
end;

function TOrmIdentityMap.CascadeLink(Db: TOrmDatabase; Found: TOrmTracked; Link: TOrmLink): Int;
var
  Related: TOrmPlan;
  RelatedClass, OwnClass: TOrmClass;
  Child: TObject;
  ChildKey: string;
  Other: TOrmTracked;
  Before, After: TList<String>;
  Everything: TList<Int>;
  Index, Position: Int;
  Still: Boolean;
  Match: TOrmColumn;
begin
  Result := 0;
  Related := RelatedPlan(Found.Plan, Link, RelatedClass);
  OwnClass := OrmClassNamed(Found.Plan.TypeName);
  if not Link.IsList then
  begin
    { a linked object: if it has no row yet it is inserted now; its key goes into the link }
    Child := OwnClass.Child(Found.Entity, Link.Nested.LowerName);
    if Child = nil then
      Exit;
    ChildKey := OrmKeyOf(Child, Related.Key);
    if not IsLoose(Related, Child, ChildKey) and ((ChildKey = '') or IsNewWithTextKey(Db, Related, ChildKey)) then
    begin
      ChildKey := InsertRow(Db, Related, Child);
      Track(Related, Child, ChildKey);
      Result := 1;
    end;
    OrmStore(Found.Entity, Found.Plan.ColumnOf(Link.By).Prop, OrmKeyValue(Related.Key.Prop.Kind, ChildKey));
    Exit;
  end;
  { a list: only if the session knows what is in the database, otherwise a list that is empty
    because never loaded would look like an emptied list }
  Before := nil;
  if not Found.Known.TryGetValue(Link.Nested.LowerName, Before) then
    Exit;
  Match := Related.ColumnOf(Link.By);
  After := TList<String>.Create();
  for Index := 0 to OwnClass.ItemCount(Found.Entity, Link.Nested.LowerName) - 1 do
  begin
    Child := OwnClass.Item(Found.Entity, Link.Nested.LowerName, Index);
    ChildKey := OrmKeyOf(Child, Related.Key);
    if IsLoose(Related, Child, ChildKey) then
    begin
      After.Add(ChildKey);
      Continue;
    end;
    OrmStore(Child, Match.Prop, OrmKeyValue(Found.Plan.Key.Prop.Kind, Found.Key));
    if (ChildKey = '') or IsNewWithTextKey(Db, Related, ChildKey) then
    begin
      ChildKey := InsertRow(Db, Related, Child);
      Track(Related, Child, ChildKey);
      Result := Result + 1;
    end
    else
    begin
      Other := Find(Related.TypeName, ChildKey);
      if Other = nil then
      begin
        { a detached object that already has its row: it is rewritten whole, and is managed from here on }
        Other := Track(Related, Child, ChildKey);
        Everything := TList<Int>.Create();
        for Position := 0 to Related.Columns.Count - 1 do
          if Related.Columns[Position] <> Related.Key then
            Everything.Add(Position);
        WriteChanges(Db, Other, Everything);
        Result := Result + 1;
      end
      else if Other.Entity <> Child then
        raise OrmFault('list-item-clash', [Found.Plan.TypeName, Link.Nested.Name, Related.TypeName, ChildKey]);
      { the managed one: if it has changed (even just the link set a moment ago) Flush writes it }
    end;
    After.Add(ChildKey);
  end;
  if Link.Orphans then
    for Index := 0 to Before.Count - 1 do
    begin
      Still := False;
      for Position := 0 to After.Count - 1 do
        if After[Position] = Before[Index] then
          Still := True;
      if Still then
        Continue;
      PrepareSql(Db, Related.Database, 'delete from ' + Related.Table + ' where ' + Related.Key.Column + ' = :k');
      BindKey(Db, 'k', Related.Key, Before[Index]);
      Db.Execute();
      Forget(Related.TypeName, Before[Index]);
      Result := Result + 1;
    end;
  Found.Known[Link.Nested.LowerName] := After;
end;

function TOrmIdentityMap.Cascade(Db: TOrmDatabase; Found: TOrmTracked): Int;
var
  Index: Int;
begin
  Result := 0;
  for Index := 0 to Found.Plan.Links.Count - 1 do
    if Found.Plan.Links[Index].Through <> '' then
      Result := Result + SyncThrough(Db, Found, Found.Plan.Links[Index])
    else if Found.Plan.Links[Index].Cascade <> '' then
      Result := Result + CascadeLink(Db, Found, Found.Plan.Links[Index]);
end;

{ A many-to-many list the session knows: the rows in the middle for the items that entered the
  list are inserted, those of the items that left are deleted. The items are not written. }
function TOrmIdentityMap.SyncThrough(Db: TOrmDatabase; Found: TOrmTracked; Link: TOrmLink): Int;
var
  Related: TOrmPlan;
  RelatedClass, OwnClass: TOrmClass;
  Before, After: TList<String>;
  Index: Int;
  ItemKey: string;
begin
  Result := 0;
  Before := nil;
  if Found.Plan.ReadOnly or not Found.Known.TryGetValue(Link.Nested.LowerName, Before) then
    Exit;
  Related := RelatedPlan(Found.Plan, Link, RelatedClass);
  OwnClass := OrmClassNamed(Found.Plan.TypeName);
  After := TList<String>.Create();
  for Index := 0 to OwnClass.ItemCount(Found.Entity, Link.Nested.LowerName) - 1 do
  begin
    ItemKey := OrmKeyOf(OwnClass.Item(Found.Entity, Link.Nested.LowerName, Index), Related.Key);
    if ItemKey = '' then
      raise OrmFault('through-item-unsaved', [Found.Plan.TypeName, Link.Nested.Name, Related.TypeName]);
    { the same item twice in the list is one row }
    if After.IndexOf(ItemKey) < 0 then
      After.Add(ItemKey);
  end;
  for Index := 0 to After.Count - 1 do
    if Before.IndexOf(After[Index]) < 0 then
    begin
      PrepareSql(Db, Found.Plan.Database, 'insert into ' + Link.Through + ' (' + Link.OwnColumn + ', ' + Link.OtherColumn + ') values (:own, :other)');
      BindKey(Db, 'own', Found.Plan.Key, Found.Key);
      BindKey(Db, 'other', Related.Key, After[Index]);
      Db.Execute();
      Result := Result + 1;
    end;
  for Index := 0 to Before.Count - 1 do
    if After.IndexOf(Before[Index]) < 0 then
    begin
      PrepareSql(Db, Found.Plan.Database, 'delete from ' + Link.Through + ' where ' + Link.OwnColumn + ' = :own and ' + Link.OtherColumn + ' = :other');
      BindKey(Db, 'own', Found.Plan.Key, Found.Key);
      BindKey(Db, 'other', Related.Key, Before[Index]);
      Db.Execute();
      Result := Result + 1;
    end;
  Found.Known[Link.Nested.LowerName] := After;
end;

{ Before deleting the row of Found: the rows of its lists declared with cascade "all". }
procedure TOrmIdentityMap.RemoveChildren(Db: TOrmDatabase; Found: TOrmTracked);
var
  Index, Position: Int;
  Link: TOrmLink;
  Related: TOrmPlan;
  RelatedClass: TOrmClass;
  Match: TOrmColumn;
  Other: TOrmTracked;
begin
  for Index := 0 to Found.Plan.Links.Count - 1 do
  begin
    Link := Found.Plan.Links[Index];
    if Link.Through <> '' then
    begin
      { many to many: the rows in the middle go with the row; the items stay }
      PrepareSql(Db, Found.Plan.Database, 'delete from ' + Link.Through + ' where ' + Link.OwnColumn + ' = :k');
      BindKey(Db, 'k', Found.Plan.Key, Found.Key);
      Db.Execute();
      Continue;
    end;
    if not Link.IsList or (Link.Cascade <> 'all') then
      Continue;
    Related := RelatedPlan(Found.Plan, Link, RelatedClass);
    Match := Related.ColumnOf(Link.By);
    PrepareSql(Db, Related.Database, 'delete from ' + Related.Table + ' where ' + Match.Column + ' = :k');
    BindKey(Db, 'k', Found.Plan.Key, Found.Key);
    Db.Execute();
    { the managed objects of those rows no longer have a row }
    for Position := 0 to FAll.Count - 1 do
    begin
      Other := FAll[Position];
      if not Other.Gone and (Other.Plan.TypeName = Related.TypeName)
          and (OrmKeyOf(Other.Entity, Match) = Found.Key) then
        Forget(Related.TypeName, Other.Key);
    end;
  end;
end;

function TOrmIdentityMap.Flush(Db: TOrmDatabase; const OnlyDatabase: string): Int;
var
  Index: Int;
  Found: TOrmTracked;
  Changed: TList<Int>;
begin
  Result := 0;
  try
    { first the linked objects (cascade): an object inserted here joins the list, and its turn comes later }
    Index := 0;
    while Index < FAll.Count do
    begin
      Found := FAll[Index];
      Index := Index + 1;
      if Found.Gone or Found.Removed or ((OnlyDatabase <> '') and (Found.Plan.Database <> OnlyDatabase)) then
        Continue;
      Result := Result + Cascade(Db, Found);
    end;
    { first what has changed, in the order in which the objects became managed }
    for Index := 0 to FAll.Count - 1 do
    begin
      Found := FAll[Index];
      if Found.Gone or Found.Removed or ((OnlyDatabase <> '') and (Found.Plan.Database <> OnlyDatabase)) then
        Continue;
      Changed := ChangedColumns(Found);
      if Changed.Count = 0 then
        Continue;
      WriteChanges(Db, Found, Changed);
      Remember(Found);
      Result := Result + 1;
    end;
    { then the rows to delete, from the last: what became managed later (a child) goes first }
    for Index := FAll.Count - 1 downto 0 do
    begin
      Found := FAll[Index];
      if Found.Gone or not Found.Removed or ((OnlyDatabase <> '') and (Found.Plan.Database <> OnlyDatabase)) then
        Continue;
      RemoveChildren(Db, Found);
      if Found.Plan.Version = nil then
      begin
        PrepareSql(Db, Found.Plan.Database, 'delete from ' + Found.Plan.Table + ' where ' + Found.Plan.Key.Column + ' = :k');
        BindKey(Db, 'k', Found.Plan.Key, Found.Key);
        Db.Execute();
      end
      else
        RemoveVersioned(Db, Found);
      Forget(Found.Plan.TypeName, Found.Key);
      Result := Result + 1;
    end;
  except
    on E: Exception do
    begin
      Db.Translate(E);
      raise;
    end;
  end;
end;

procedure TOrmIdentityMap.BeforeCommit(Db: TOrmDatabase; const Conn: string);
begin
  Flush(Db, Conn);
end;

procedure TOrmIdentityMap.AfterRollback(const Conn: string);
begin
  { what the objects say is no longer what the database has: start over }
  Clear();
end;

function TOrmIdentityMap.Unwritten: string;
var
  Index, Position: Int;
  Found: TOrmTracked;
  Changed: TList<Int>;
begin
  Result := '';
  for Index := 0 to FAll.Count - 1 do
  begin
    Found := FAll[Index];
    if Found.Gone then
      Continue;
    if Found.Removed then
    begin
      if Result <> '' then
        Result := Result + '; ';
      Result := Result + Found.Plan.TypeName + ' ' + Found.Key + ' (' + OrmFaultText('to-remove', ['']) + ')';
      Continue;
    end;
    Changed := ChangedColumns(Found);
    if Changed.Count = 0 then
      Continue;
    if Result <> '' then
      Result := Result + '; ';
    Result := Result + Found.Plan.TypeName + ' ' + Found.Key + ' (';
    for Position := 0 to Changed.Count - 1 do
    begin
      if Position > 0 then
        Result := Result + ', ';
      Result := Result + Found.Plan.Columns[Changed[Position]].Prop.Name;
    end;
    Result := Result + ')';
  end;
end;

procedure TOrmIdentityMap.Forget(const TypeName, Key: string);
begin
  if Find(TypeName, Key) = nil then
    Exit;
  Find(TypeName, Key).Gone := True;
  { the slot stays, empty: Find reads it as "not managed" }
  FByKey[NameOf(TypeName, Key)] := nil;
  FCount := FCount - 1;
end;

procedure TOrmIdentityMap.Clear;
begin
  FAll := TList<TOrmTracked>.Create();
  FByKey := TOrderedDictionary<string, TOrmTracked>.Create();
  FLoose := TOrderedDictionary<string, TOrmTracked>.Create();
  FCount := 0;
end;

function TOrmIdentityMap.IsLoose(Plan: TOrmPlan; Entity: TObject; const Key: string): Boolean;
var
  Found: TOrmTracked;
begin
  Found := nil;
  Result := (Key <> '') and FLoose.TryGetValue(NameOf(Plan.TypeName, Key), Found) and (Found <> nil) and (Found.Entity = Entity);
end;

function TOrmIdentityMap.SameTable(Found: TOrmTracked; Plan: TOrmPlan): Boolean;
begin
  Result := not Found.Gone and (LowerCase(Found.Plan.Table) = LowerCase(Plan.Table))
    and (LowerCase(Found.Plan.Database) = LowerCase(Plan.Database));
end;

function TOrmIdentityMap.LinksPending(Found: TOrmTracked): Boolean;
var
  Index, Position: Int;
  Link: TOrmLink;
  Related: TOrmPlan;
  RelatedClass, OwnClass: TOrmClass;
  Before, After: TList<String>;
  Child: TObject;
  ItemKey: string;
begin
  Result := False;
  if Found.Plan.ReadOnly then
    Exit;
  OwnClass := OrmClassNamed(Found.Plan.TypeName);
  for Index := 0 to Found.Plan.Links.Count - 1 do
  begin
    Link := Found.Plan.Links[Index];
    if (Link.Through = '') and (Link.Cascade = '') then
      Continue;
    Related := RelatedPlan(Found.Plan, Link, RelatedClass);
    if not Link.IsList then
    begin
      Child := OwnClass.Child(Found.Entity, Link.Nested.LowerName);
      if (Child <> nil) and (OrmKeyOf(Child, Related.Key) <> OrmKeyOf(Found.Entity, Found.Plan.ColumnOf(Link.By))) then
        Exit(True);
      Continue;
    end;
    Before := nil;
    if not Found.Known.TryGetValue(Link.Nested.LowerName, Before) then
      Continue;
    After := TList<String>.Create();
    for Position := 0 to OwnClass.ItemCount(Found.Entity, Link.Nested.LowerName) - 1 do
    begin
      ItemKey := OrmKeyOf(OwnClass.Item(Found.Entity, Link.Nested.LowerName, Position), Related.Key);
      if (ItemKey = '') or (Before.IndexOf(ItemKey) < 0) then
        Exit(True);
      After.Add(ItemKey);
    end;
    if (Link.Through <> '') or Link.Orphans then
      for Position := 0 to Before.Count - 1 do
        if After.IndexOf(Before[Position]) < 0 then
          Exit(True);
  end;
end;

function TOrmIdentityMap.PendingOn(Plan: TOrmPlan): string;
var
  Index: Int;
  Found: TOrmTracked;
begin
  Result := '';
  for Index := 0 to FAll.Count - 1 do
  begin
    Found := FAll[Index];
    if SameTable(Found, Plan) and (Found.Removed or (ChangedColumns(Found).Count > 0) or LinksPending(Found)) then
      Exit(Found.Plan.TypeName + ' ' + Found.Key);
  end;
end;

procedure TOrmIdentityMap.ForgetTable(Plan: TOrmPlan);
var
  Index: Int;
  Found: TOrmTracked;
begin
  for Index := 0 to FAll.Count - 1 do
  begin
    Found := FAll[Index];
    if not SameTable(Found, Plan) then
      Continue;
    FLoose[NameOf(Found.Plan.TypeName, Found.Key)] := Found;
    Forget(Found.Plan.TypeName, Found.Key);
  end;
end;

function TOrmIdentityMap.Count: Int;
begin
  Result := FCount;
end;

function OrmIdentityMapOf(Db: TOrmDatabase): TOrmIdentityMap;
begin
  if Db.Attached() = nil then
    Db.Attach(TOrmIdentityMap.Create());
  Result := TOrmIdentityMap(Db.Attached());
end;

function TOrmDao.Entities: TOrmIdentityMap;
begin
  Result := OrmIdentityMapOf(Db());
end;

function TOrmDao.IsFollowed(Entity: TObject): Boolean;
var
  Found: TOrmTracked;
begin
  Found := Entities().Find(Plan().TypeName, KeyOf(Entity));
  Result := (Found <> nil) and (Found.Entity = Entity) and not Found.Removed;
end;

procedure TOrmDao.NeedFollowed(Entity: TObject; const What: string);
begin
  NeedSameClass(Entity, What);
  if not IsFollowed(Entity) then
    raise OrmFault('not-managed', [Title(), What]);
end;

function TOrmDao.Adopt(Source: TOrmPlan; Row: TObject): TObject;
var
  Found: TOrmTracked;
  KeyValue: string;
begin
  KeyValue := OrmKeyOf(Row, Source.Key);
  Found := Entities().Find(Source.TypeName, KeyValue);
  if Found <> nil then
    Exit(Found.Entity);
  Entities().Track(Source, Row, KeyValue);
  Result := Row;
end;

function TOrmDao.FindKey(const KeyValue: string): TObject;
var
  Found: TOrmTracked;
begin
  Found := Entities().Find(Plan().TypeName, KeyValue);
  if Found <> nil then
  begin
    { a row to delete is already gone }
    if Found.Removed then
      Exit(nil);
    Exit(Found.Entity);
  end;
  Result := NewEntity();
  if GetKey(KeyValue, Result) then
    Entities().Track(Plan(), Result, KeyValue)
  else
    Result := nil;
end;

function TOrmDao.RequireKey(const KeyValue: string): TObject;
begin
  Result := FindKey(KeyValue);
  if Result = nil then
    Db().NotFound(OrmFaultText('no-row', [Plan().TypeName, Plan().Key.Column, KeyValue]));
end;

procedure TOrmDao.Query(Example: TOrmExample; Into: TList<TObject>);
begin
  Search(Example, '', False, 0, -1, Into, True);
end;

procedure TOrmDao.QuerySome(Example: TOrmExample; Offset, Limit: Int64; Into: TList<TObject>);
begin
  if Limit < 0 then
    Limit := 0;
  if Offset < 0 then
    Offset := 0;
  Search(Example, '', False, Offset, Limit, Into, True);
end;

function TOrmDao.QueryFirst(Example: TOrmExample): TObject;
var
  Found: TList<TObject>;
begin
  Result := nil;
  Found := TList<TObject>.Create();
  Search(Example, '', False, 0, 1, Found, True);
  if Found.Count > 0 then
    Result := Found[0];
end;

function TOrmDao.Refresh(Entity: TObject): Boolean;
var
  Read: TObject;
  Index: Int;
begin
  NeedFollowed(Entity, 'Refresh');
  { into a new object, and from there column by column: a NULL column does not leave the old value }
  Read := NewEntity();
  Result := GetKey(KeyOf(Entity), Read);
  if not Result then
  begin
    Entities().Forget(Plan().TypeName, KeyOf(Entity));
    Exit;
  end;
  for Index := 0 to Plan().Columns.Count - 1 do
    OrmStore(Entity, Plan().Columns[Index].Prop, OrmLoad(Read, Plan().Columns[Index].Prop));
  Entities().Remember(Entities().Find(Plan().TypeName, KeyOf(Entity)));
end;

function TOrmDao.Persist(Entity: TObject): Int64;
var
  Found: TOrmTracked;
  Index: Int;
begin
  NeedSameClass(Entity, 'Persist');
  if IsFollowed(Entity) then
    raise OrmFault('already-managed', [Title()]);
  if KeyOf(Entity) <> '' then
  begin
    Found := Entities().Find(Plan().TypeName, KeyOf(Entity));
    if Found <> nil then
      raise OrmFault('persist-clash', [Title(), KeyOf(Entity)]);
  end;
  Result := Save(Entity);
  Found := Entities().Track(Plan(), Entity, KeyOf(Entity));
  { for an object just inserted the database has no linked objects: its lists are known, empty }
  for Index := 0 to Plan().Links.Count - 1 do
    if Plan().Links[Index].IsList then
      Entities().KnowList(Found, Plan().Links[Index].Nested.LowerName, TList<String>.Create());
  try
    Entities().Cascade(Db(), Found);
  except
    on E: Exception do
    begin
      Db().Translate(E);
      raise;
    end;
  end;
end;

procedure TOrmDao.Remove(Entity: TObject);
begin
  NeedFollowed(Entity, 'Remove');
  NeedWritable(Plan(), 'Remove');
  Entities().Find(Plan().TypeName, KeyOf(Entity)).Removed := True;
end;

function TOrmDao.Flush: Int;
begin
  Result := Entities().Flush(Db(), '');
end;

procedure TOrmDao.Evict(Entity: TObject);
begin
  NeedSameClass(Entity, 'Evict');
  if IsFollowed(Entity) then
    Entities().Forget(Plan().TypeName, KeyOf(Entity));
end;

function TOrmDao.Contains(Entity: TObject): Boolean;
begin
  NeedSameClass(Entity, 'Contains');
  Result := IsFollowed(Entity);
end;

procedure TOrmDao.Clear;
begin
  Entities().Clear();
end;

function TOrmDao.GetKey(const KeyValue: string; Target: TObject): Boolean;
begin
  NeedSameClass(Target, 'Get');
  Result := False;
  try
    PrepareSql(Db(), Plan().Database, 'select ' + OrmSelectList(Plan(), '', '') + ' from ' + Plan().Table + ' where ' + Plan().Key.Column + ' = :k'
      + OrmAndFilter(Plan(), ''));
    BindKey(Db(), 'k', Plan().Key, KeyValue);
    Result := not Db().EOF();
    if Result then
      Fill(Target);
  except
    on E: Exception do
    begin
      Db().Translate(E);
      raise;
    end;
  end;
end;

function TOrmDao.IntegerKey(KeyValue: Int64; const What: string): string;
begin
  if Plan().Key.Prop.Kind <> okInteger then
    raise OrmFault('key-is-text', [Title(), What]);
  if KeyValue = 0 then
    Result := ''
  else
    Result := IntToStr(KeyValue);
end;

function TOrmDao.TextKey(const KeyText, What: string): string;
begin
  if Plan().Key.Prop.Kind <> okText then
    raise OrmFault('key-is-integer', [Title(), What]);
  Result := KeyText;
end;

function TOrmDao.KeyNumber(const KeyValue: string): Int64;
begin
  if (Plan().Key.Prop.Kind <> okInteger) or (KeyValue = '') then
    Result := 0
  else
    Result := StrToInt64(KeyValue);
end;

function TOrmDao.Get(KeyValue: Int64; Target: TObject): Boolean;
begin
  Result := GetKey(IntegerKey(KeyValue, 'Get'), Target);
end;

function TOrmDao.GetByText(const KeyText: string; Target: TObject): Boolean;
begin
  Result := GetKey(TextKey(KeyText, 'GetByText'), Target);
end;

procedure TOrmDao.Load(KeyValue: Int64; Target: TObject);
begin
  if not Get(KeyValue, Target) then
    Db().NotFound(OrmFaultText('no-row', [Plan().TypeName, Plan().Key.Column, IntToStr(KeyValue)]));
end;

procedure TOrmDao.LoadByText(const KeyText: string; Target: TObject);
begin
  if not GetByText(KeyText, Target) then
    Db().NotFound(OrmFaultText('no-row', [Plan().TypeName, Plan().Key.Column, KeyText]));
end;

function TOrmDao.Exists(KeyValue: Int64): Boolean;
begin
  Result := RowKeyThere(IntegerKey(KeyValue, 'Exists'), True);
end;

function TOrmDao.ExistsByText(const KeyText: string): Boolean;
begin
  Result := RowKeyThere(TextKey(KeyText, 'ExistsByText'), True);
end;

function TOrmDao.RowThere(KeyValue: Int64; Seen: Boolean): Boolean;
begin
  Result := RowKeyThere(IntegerKey(KeyValue, 'RowThere'), Seen);
end;

function TOrmDao.Delete(KeyValue: Int64): Boolean;
begin
  Result := DeleteKey(IntegerKey(KeyValue, 'Delete'));
end;

function TOrmDao.DeleteByText(const KeyText: string): Boolean;
begin
  Result := DeleteKey(TextKey(KeyText, 'DeleteByText'));
end;

function TOrmDao.Find(KeyValue: Int64): TObject;
begin
  Result := FindKey(IntegerKey(KeyValue, 'Find'));
end;

function TOrmDao.FindByText(const KeyText: string): TObject;
begin
  Result := FindKey(TextKey(KeyText, 'FindByText'));
end;

function TOrmDao.Require(KeyValue: Int64): TObject;
begin
  Result := RequireKey(IntegerKey(KeyValue, 'Require'));
end;

function TOrmDao.RequireByText(const KeyText: string): TObject;
begin
  Result := RequireKey(TextKey(KeyText, 'RequireByText'));
end;


{ Whether the row is in the table; Seen: only if the class sees it (its fixed filter). A write
  asks without the filter: what it wrote is there even if the class does not find it. }
function TOrmDao.RowKeyThere(const KeyValue: string; Seen: Boolean): Boolean;
var
  Filter: string;
begin
  Result := False;
  Filter := '';
  if Seen then
    Filter := OrmAndFilter(Plan(), '');
  try
    PrepareSql(Db(), Plan().Database, 'select ' + Plan().Key.Column + ' from ' + Plan().Table + ' where ' + Plan().Key.Column + ' = :k' + Filter);
    BindKey(Db(), 'k', Plan().Key, KeyValue);
    Result := not Db().EOF();
  except
    on E: Exception do
    begin
      Db().Translate(E);
      raise;
    end;
  end;
end;

procedure TOrmDao.FindAll(Into: TList<TObject>);
var
  Entity: TObject;
begin
  try
    PrepareSql(Db(), Plan().Database, 'select ' + OrmSelectList(Plan(), '', '') + ' from ' + Plan().Table + WhereOf(TOrmQuery.Create(), nil, nil)
      + ' order by ' + Plan().Key.Column);
    while not Db().EOF() do
    begin
      Entity := NewEntity();
      Fill(Entity);
      Into.Add(Entity);
      Db().Next();
    end;
  except
    on E: Exception do
    begin
      Db().Translate(E);
      raise;
    end;
  end;
end;

function TOrmDao.Count: Int64;
begin
  Result := 0;
  try
    PrepareSql(Db(), Plan().Database, 'select count(*) as row_count from ' + Plan().Table + WhereOf(TOrmQuery.Create(), nil, nil));
    Result := Db().FieldInt('row_count');
  except
    on E: Exception do
    begin
      Db().Translate(E);
      raise;
    end;
  end;
end;

function TOrmDao.Save(Entity: TObject): Int64;
begin
  NeedSameClass(Entity, 'Save');
  Result := KeyNumber(InsertRow(Db(), Plan(), Entity));
end;

function TOrmDao.Update(Entity: TObject): Boolean;
var
  Index: Int;
  Pairs, Condition: string;
  Column: TOrmColumn;
  ReadVersion: Int64;
begin
  NeedSameClass(Entity, 'Update');
  NeedWritable(Plan(), 'Update');
  Result := False;
  Pairs := '';
  ReadVersion := 0;
  for Index := 0 to Plan().Columns.Count - 1 do
  begin
    Column := Plan().Columns[Index];
    if (Column = Plan().Key) or (Column = Plan().Version) or (Column.Formula <> '') then
      Continue;
    if Pairs <> '' then
      Pairs := Pairs + ', ';
    Pairs := Pairs + Column.Column + ' = :p' + IntToStr(Index);
  end;
  Condition := Plan().Key.Column + ' = :k';
  if Plan().Version <> nil then
  begin
    { the row is written only if it still has the version the object carries, and takes the next one }
    ReadVersion := OrmLoad(Entity, Plan().Version.Prop).IntValue;
    if Pairs <> '' then
      Pairs := Pairs + ', ';
    Pairs := Pairs + Plan().Version.Column + ' = :vnext';
    Condition := Condition + ' and ' + Plan().Version.Column + ' = :vread';
  end;
  { a key-only table has nothing to update: it is enough to know whether the row exists }
  if Pairs = '' then
    Exit(RowKeyThere(KeyOf(Entity), False));
  try
    PrepareSql(Db(), Plan().Database, 'update ' + Plan().Table + ' set ' + Pairs + ' where ' + Condition);
    for Index := 0 to Plan().Columns.Count - 1 do
    begin
      Column := Plan().Columns[Index];
      if (Column <> Plan().Key) and (Column <> Plan().Version) and (Column.Formula = '') then
        Bind('p' + IntToStr(Index), Entity, Column);
    end;
    BindKey(Db(), 'k', Plan().Key, KeyOf(Entity));
    if Plan().Version <> nil then
    begin
      Db().ParamInteger('vnext', ReadVersion + 1);
      Db().ParamInteger('vread', ReadVersion);
    end;
    { MySQL counts zero rows if the values are already those: then check whether the row exists }
    Result := Db().Execute() > 0;
  except
    on E: Exception do
    begin
      Db().Translate(E);
      raise;
    end;
  end;
  if Result then
  begin
    if Plan().Version <> nil then
      OrmStore(Entity, Plan().Version.Prop, OrmInteger(ReadVersion + 1));
    Exit;
  end;
  Result := RowKeyThere(KeyOf(Entity), False);
  { with a version a write always changes the row: zero means someone else wrote first }
  if Result and (Plan().Version <> nil) then
    Db().Stale(OrmFaultText('row-stale', [Plan().TypeName, Plan().Key.Column, KeyOf(Entity), IntToStr(ReadVersion)]));
end;

procedure TOrmDao.SaveOrUpdate(Entity: TObject);
begin
  NeedSameClass(Entity, 'SaveOrUpdate');
  if (KeyOf(Entity) = '') or not Update(Entity) then
    Save(Entity);
end;

function TOrmDao.DeleteKey(const KeyValue: string): Boolean;
begin
  NeedWritable(Plan(), 'Delete');
  Result := False;
  try
    PrepareSql(Db(), Plan().Database, 'delete from ' + Plan().Table + ' where ' + Plan().Key.Column + ' = :k');
    BindKey(Db(), 'k', Plan().Key, KeyValue);
    Result := Db().Execute() > 0;
  except
    on E: Exception do
    begin
      Db().Translate(E);
      raise;
    end;
  end;
end;

initialization
  GPlansLock := TDbLock.Create();
end.
