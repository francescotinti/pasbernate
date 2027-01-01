# pasbernate

A small ORM for the [Blaise](https://github.com/graemeg/blaise) Pascal compiler, **inspired by
Hibernate**: if you have used Hibernate (or JPA, or NHibernate) you already know how it works. It sits
on top of [basedb](https://github.com/francescotinti/basedb) and talks to SQLite, PostgreSQL, MySQL
and MariaDB.

It is deliberately small. It is not a port of Hibernate and is not affiliated with it: it takes the
ideas (a session that manages objects, dirty checking, cascades, query by example) and the names,
so that the code reads familiar.

## If you know Hibernate

| Hibernate | pasbernate |
|---|---|
| `Session` | `TOrmSession`: `CreateQuery`, `Get`, `Persist`, `Remove`, `Flush` for every class, from one door |
| the persistence context (first-level cache) | `TOrmIdentityMap`, one per unit of work, behind the session and the DAOs |
| `session.find(Class, id)` | `Dao.Find(Key)` (nil if there is no row), `Dao.Require(Key)` (raises) |
| `session.persist(entity)` | `Dao.Persist(Entity)` |
| `session.remove(entity)` | `Dao.Remove(Entity)` |
| `session.flush()`, dirty checking | `Dao.Flush()`: one `update` per changed object, with the changed columns only |
| `refresh`, `evict`, `contains`, `clear` | the same names on the DAO |
| first-level cache (identity) | inside a unit of work the same row is the same object, for every DAO |
| detached objects | `Get`, `Load`, `FindAll`, `FindFiltered`… return objects the session does not manage; `Save`, `Update`, `Delete` write them explicitly |
| `hbm.xml` / annotations | a `TOrmMapping`: `Table`, `Key`, `Column`, `Skip`, `EmptyIsNull`, `OnlyListed`; `Length`, `NotNull`, `Unique`, `ForeignKey` for the schema; given by the class, or by the program at start-up (`OrmDeclareMapping`) |
| `many-to-one`, `one-to-many` | `Mapping.Reference('Author', 'AuthorId')`, `Mapping.Children('Books', 'AuthorId', 'Title')` |
| `many-to-many` | `Mapping.ManyToMany('Tags', 'book_tags', 'book_id', 'tag_id')`: the table in the middle has no class |
| `length`, `not-null`, `unique`, `foreign-key` | `Mapping.Length('Name', 80)`, `NotNull('Name')`, `Unique('Name')`, `ForeignKey('Author')`: written in the schema, checked by the database (*Lengths and constraints*, below) |
| `cascade`, `orphanRemoval` | `Mapping.Cascade('Books', 'save' or 'all')`, `Mapping.DeleteOrphans('Books')` |
| `@Version` (optimistic locking) | `Mapping.Version('Version')`: every write asks for the version that was read and stores the next; a row written by someone else in the meantime raises the host's "stale" error (`EOrmStale`) |
| `mutable="false"` (`@Immutable`) | `Mapping.ReadOnly()`: every write is refused, and the session never writes such an object |
| `type="yes_no"`, `true_false` | `Mapping.BooleanAs('Active', 'Y', 'N')`: a Boolean stored as two texts |
| `Disjunction`, `Projections` | `AnyOf(group)`; `CountBy`, `SumOf`, `SumFloatOf`, `CountFiltered`, `CountSorted` |
| `Example`, `Criteria` | `TOrmExample`: a sample object plus `WhereText`, `WhereInteger`, `WhereNull`, `OrderBy`…; `'Author.Name'`, `'Author.Country.Name'` go through linked objects (`Reference`) with an inner join, like `root.get("author").get("name")` |
| `root.join("author", JoinType.LEFT)`, `createAlias(…, LEFT_OUTER_JOIN)` | `Example.LeftJoin('Author')`: the rows with no author stay; see *Paths through links* below |
| `session.createQuery("from Cat c where …")` (HQL) | `Dao.CreateQuery('from TCat c where …')`: see *The query language* below |
| `query.executeUpdate()` | `Dao.CreateQuery('update TCat c set … where …').Execute()`, and `delete`: see *Changing many rows* below |
| `FlushMode.AUTO` | inside a transaction a query for managed objects flushes first |
| transaction commit flushes | `Database.Transact('main', @Work)`: flush, commit; an exception rolls back and clears the session |
| reflection, proxies, bytecode enhancement | none: Blaise has no reflection. Each class has a **descriptor** (`TOrmClass`) that lists its properties and reads and writes them |

Not there yet: transparent lazy loading (there is `Need`, below), applying a schema change by itself (there is the draft of it), composite keys,
inheritance. The key is one property: an integer the database chooses, or a text the program gives
(below, "A text key").

## A first look

    TAuthor = class
    public
      Id: Int64;
      Name: string;
      Born: TDate;
      Books: TList<TBook>;
    end;

    TAuthorDao = class(TOrmDao)
    protected
      function NewEntity: TObject; override;        // Result := TAuthor.Create();
    end;

The mapping, where a Hibernate user would write annotations or an `hbm.xml` file, is a method of the
class. Having it is what makes the class an entity (the `@Entity` of this library):

    procedure TAuthor.Mapping(Into: TOrmMapping);
    begin
      Into.Table('authors');                 // columns follow the property names: Name -> name,
      Into.Database('main');                 // AuthorId -> author_id
      Into.Children('Books', 'AuthorId', 'Title');
      Into.Cascade('Books', 'all');
      Into.DeleteOrphans('Books');
    end;

A unit of work (one web request, one job):

    Database := TOrmBasedb.Create();
    Database.Add('main', Connection);          // a basedb TDbConnection
    Authors := TAuthorDao.Create(Database);

    Author := TAuthor(Authors.Require(7));     // managed by the session
    Author.Name := 'Italo Calvino';
    Authors.Flush();                           // update authors set name = :name where id = :key

    Found := TList<TObject>.Create();
    Authors.FindFiltered(TOrmExample.Create(nil).WhereText('Name', ocStartsWith, 'Cal').OrderBy('Name'), Found);
    { a criterion or an order can go through a linked object: the table is joined (inner join: a book with no author is lost) }
    Books.FindFiltered(TOrmExample.Create(nil).WhereText('Author.Name', ocEqual, 'Calvino').OrderBy('Author.Name').OrderBy('Title'), Found);
    { LeftJoin: the books with no author stay (Hibernate's JoinType.LEFT) }
    Books.FindFiltered(TOrmExample.Create(nil).LeftJoin('Author').OrderBy('Author.Name').OrderBy('Title'), Found);
    { Fetch: each book comes with its author, read in the same statement (Hibernate's join fetch); no book is lost }
    Books.FindFiltered(TOrmExample.Create(nil).Fetch('Author').OrderBy('Title'), Found);
    { "or": a group of alternatives is one more condition (Hibernate's disjunction) }
    Books.FindFiltered(TOrmExample.Create(nil).WhereInteger('Pages', ocGreater, 100)
      .AnyOf(TOrmExample.Create(nil).WhereText('Title', ocContains, 'storia').WhereText('Author.Name', ocContains, 'storia')), Found);
    { projections: counts for each value, sums, without reading the rows }
    Books.CountBy(nil, 'Author.Name', Counts);        { TList<TOrmCount>: Text(), Count, IsNull }
    Pages := Books.SumOf(nil, 'Pages');

When to use `Fetch`: measured with the database on the same machine (2026-12-26, basedb `1d2eb2d`
or later), on the first pages of a list it is 15 to 30% quicker than a search followed by
`LoadReferences`; on far pages (a large offset) it is slower, because the join is done for the
skipped rows too; on a whole table the two are about the same.

With `TOrmBasedb`, call `Close` at the end of each unit of work: it closes the statement it
prepared last. A program that creates one for every request and never closes it runs out of
prepared statements on MySQL (the server stops at `max_prepared_stmt_count`, 16 382 unless
changed). The library does not close it by itself: only the program knows where a unit of work ends.

Writes happen when you ask (`Flush`) and at the end of `Transact`, never by themselves when the
unit of work ends.

### A text key

The key of a class may be a text the program gives (in Hibernate: an assigned identifier), like the
code of a country:

    procedure TCountry.Mapping(Into: TOrmMapping);
    begin
      Into.Table('countries');
      Into.Key('Code');                        // a string property
    end;

    Countries.Save(Italy);                     // Italy.Code = 'IT'; an empty code is refused
    Italy := TCountry(Countries.FindByText('IT'));
    Italy.Name := 'Italia';
    Countries.Flush();                         // update countries set name = :p where code = :k

The methods that take a key have a twin for a text: `GetByText`, `LoadByText`, `ExistsByText`,
`DeleteByText`, `FindByText`, `RequireByText`, and `GetByText` and `RequireByText` on the session.
Each kind refuses a class of the other kind, with a message that names the right method. `Save` and
`Persist` return 0: there is no number to give. Everything else is the same for the two kinds:
searches by example, managed objects, `Flush`, `Refresh`, `Remove`, the query language (`c.Code`,
or `c.id`), the schema (`text primary key`; `varchar(190) primary key` on MySQL).

To know: the database never chooses a text key, so there is no "new or already there?" to read
from the key: `SaveOrUpdate` tries the update first. MySQL and MariaDB compare texts without
looking at case while the session does: `'IT'` and `'it'` are one row there and two objects here.
Links work with a text key as with a number: the column of a `Reference` holds the code (a string
property, `EmptyIsNull` for "no country"), a list goes by the code its items carry, the table in
the middle of a `ManyToMany` holds it, and `Fetch`, `Need` and the joins of the query language go
through it. The column of a link and the key it points to must be of the same kind. With a cascade,
a linked object with a text key has its key before it has a row: the session asks the table
whether the row is there (one read) and inserts it if not. In the schema a column that holds a
text key is `text` (`varchar(190)` on MySQL, where it is indexed), or has the length the key
declares (`Length`).

### Versions

    Into.Version('Version');     { an integer column; a new row starts from the value the object has }

    Book := TBook.Create();
    Books.Load(7, Book);         { Version = 3 }
    Book.Title := 'Second edition';
    Books.Update(Book);          { update … set …, version = 4 where id = 7 and version = 3; Book.Version = 4 }

If the row no longer has version 3 the write raises `EOrmStale` (with `TOrmBasedb`; a host with its
own port chooses the class in `Stale`) and nothing is written. As in Hibernate:

- a **detached** object (`Get`, `Load`, `Update`) carries its version: the one in the object is
  asked for. That is how a web form says what it had read: the version travels in a hidden field
  and goes back into the object before `Update`;
- a **managed** object (`Find`, `Require`, `Query`, then `Flush`) has the version the session read:
  a number written by hand into the property is ignored, and overwritten at the next write.

`Remove` asks for the version as well; a row already gone is not an error. `Delete(Key)`, which
has no object, does not ask (like a bulk delete in Hibernate). A row that does not exist is still
`False` from `Update` and "no longer there" from `Flush`: stale means it exists with another
version.

### Many to many

    Into.ManyToMany('Tags', 'book_tags', 'book_id', 'tag_id', 'Name');   { in TBook.Mapping; Tags: TList<TTag> }

    Books.LoadChildren(Book, 'Tags');           { one read; LoadChildrenOf for a list of books }
    Book.Tags.Add(TTag(Tags.Require(4)));
    Book.Tags.Delete(0);
    Books.Flush();                              { one row inserted in book_tags, one deleted }

The table in the middle has two columns and no class. For a managed object whose list the
session knows (loaded with `LoadChildren`, or an object just made with `Persist`), `Flush` inserts
the rows of the items that entered the list and deletes those of the items that left; a list never
loaded is not touched. The items themselves are never written (there is no cascade here): an item
without a row yet is an error. Removing the owner removes its rows in the middle, not the items;
removing an item does not remove the rows that point to it. Criteria and `Fetch` do not go through
a list.

### Loading a link when it is needed

Hibernate loads a lazy association the moment the program touches it, through a proxy. Blaise has
no proxies, so the program says it: `Need`.

    Books.Query(nil, Shelf);                    // managed objects, no link loaded
    for Index := 0 to Shelf.Count - 1 do
    begin
      Books.Need(Shelf[Index], 'Author');       // one read at the first turn, none after
      WriteLn(TBook(Shelf[Index]).Author.Name);
    end;

- The link is loaded only if it is not there yet: `Need` returns for how many objects it was
  loaded, 0 if there was nothing to do.
- The objects that came from the same search are loaded together, with one read (Hibernate's
  batch fetching): asking inside a loop does not cost a read per object.
- The session remembers what `Need` loaded: a link found empty is not read again in the same unit
  of work. A list loaded with `LoadChildren`, or filled by the program, counts as there.
- It works for a linked object, a list of children and a many-to-many list; only for managed
  objects (a detached one has `LoadReference` and `LoadChildren`).

### The session: one door for every class

As in Hibernate, the session is the one door of a unit of work, for every class:

    Session := TOrmSession.Create(Database);
    Session.CreateQuery('from TBook b where b.Author.Name = :name order by b.Title')
      .SetText('name', 'Calvino').List(Found);
    Book := TBook(Session.Get('TBook', 7));       { nil if the row is not there; Require raises }
    Book.Pages := 120;
    Session.Persist(Another);                     { a new row; the object is managed from here on }
    Session.Remove(Old);
    Session.Flush();                              { only the changed columns; inside Transact the commit does it }

| Hibernate | here |
|---|---|
| `session.createQuery(hql)` | `Session.CreateQuery(text)`: the class is the one after `from` |
| `session.getNamedQuery(name)` | `Session.NamedQuery('TBook', 'longerThan')`: names belong to a class |
| `session.get(Book.class, 7)` | `Session.Get('TBook', 7)`: the class by name |
| `session.load` / `getReference` | `Session.Require('TBook', 7)`: reads at once, an error if the row is not there (no proxies) |
| `persist`, `remove`, `refresh`, `evict`, `contains`, `flush`, `clear` | the same names |
| `Hibernate.initialize(a.getBooks())` | `Session.Need(Author, 'Books')` |
| `session.beginTransaction()` | on the database: `Database.Transact('main', @Work)`, `BeginTransaction`, `Commit`, `Rollback` |
| `merge`, `lock`, `saveOrUpdate` | not on the session; `SaveOrUpdate` is on the DAO |

A session is light: it holds a DAO per class (`Session.DaoOf('TBook')`, for search by example and the
rest) and no rows. The managed objects are in the identity map of the database session, so the same
row is the same object whoever reads it: the session, a query, a DAO you wrote. A DAO class of your
own is still the place for the searches of one class; the session is for the code that works on
several.

### The query language

A query written as text, about classes and properties instead of tables and columns, in the
manner of HQL. The DAO translates it with the mapping; the objects it gives are managed by the
session, like those of `Query`.

> **Changed on 2027-01-01: a path with dots is an inner join, as in Hibernate**, in the query language and in the
> criteria of the DAO. Before, `b.Author.Name` and `WhereText('Author.Name', …)` were a left join and a book with no
> author stayed among the results. Now it is left out, wherever the path is written: in `where`, `select`,
> `order by`, `group by`, `having`; in `Where…`, `AnyOf`, `OrderBy`, `CountBy`, `SumOf`, `FindSorted`; and `update`
> and `delete` do not touch its row. To have what there was before: in a query, `left join b.Author a`, and `a.Name` in
> place of `b.Author.Name`; in the criteria, `LeftJoin('Author')`. The whole rule is in *Paths through links*, below.

    Books.CreateQuery('from TBook b where b.Author.Name = :name and (b.Pages > 100 or b.Title like ''Il %'') order by b.Title')
      .SetText('name', 'Calvino')
      .List(Found);

    Query := Books.CreateQuery('from TBook order by Pages desc');
    Query.SetFirst(20).SetMax(10).List(Page);      // setFirstResult, setMaxResults
    Total := Query.Count();                         // how many, without order and paging
    Longest := TBook(Query.First());                // the first one, or nil

- `from Class`, with an alias or without (`from TBook`, `from TBook b`, `from TBook as b`): the
  class is the one of the DAO. Without an alias the properties are named alone (see «several classes» for who
  has them). `select b` (or
  `select distinct b`) may come first, or after everything but the order (`from TBook b where …
  select b.Title order by …`). `/* a comment */` can be wherever a space can.
- `where`: `= <> != < <= > >=`, `[not] like`, `[not] ilike`, `[not] in (…)`, `[not] between … and …`,
  `is [not] null`, `is [not] true`, `is [not] false`, `and`, `or`, `not`, parentheses, `+ - * / %`,
  `||`, `case`, and the functions of the table below.
- `case when b.Pages > 300 then 'long' when b.Pages > 100 then 'medium' else 'short' end`, and
  `case b.Pages when 10 then 'ten' else 'other' end`: wherever a value can be, so in `select`, in a
  condition, in `order by`, in `group by`, inside a `sum`. What it gives must be of one type (whole
  numbers and numbers with decimals together are numbers with decimals); `then null` is allowed, and
  without an `else` the rest is NULL.
- `/` between two whole numbers is a whole number on every database, the decimals cut: `3 / 2` is 1,
  `-3 / 2` is -1 (HQL does it only with `portable_integer_division`; MySQL and MariaDB by themselves give
  1.5). To have the decimals, one of the two must have them: `b.Pages / 2.0`.
- A Boolean is a condition by itself: `where a.Active and not b.Sold`, also when it is stored as two
  texts (`BooleanAs`). With no value (NULL) neither `a.Active` nor `not a.Active` holds; `is true`
  and its sisters always answer: `a.Active is not true` finds the rows with no value too.
- `like … escape '!'`: the character that makes a `%` or a `_` of the pattern count for itself (a text
  of one character, or a parameter). Without it PostgreSQL, MySQL and MariaDB take the backslash as
  one, SQLite takes none: where the pattern can hold a backslash, say it. `ilike` does not look at
  the case: on PostgreSQL it is its own `ilike`, elsewhere `lower()` on both sides (on SQLite only
  the letters from a to z); its `escape` cannot be a letter.
- `||` joins two texts (`concat` on MySQL and MariaDB, where `||` means «or»); with a NULL the result
  is NULL on every database. `%` is the remainder of two whole numbers, with the sign of the first;
  numbers with decimals are refused. `||` binds less than `+`, as in HQL.
- Joins written in the query: `[inner | left [outer]] join alias.Link [[as] alias] [with | on condition]`
  (`on` is the word of JPQL, `with` the one of Hibernate: the same thing, a condition more, which can go
  through other links: `left join a.Books b with b.Author.Country.Name = 'Italia'`),
  for a linked object or for a list (many to many too). A joined list gives **one row per item**,
  as in HQL: an author with two books that match comes twice; `select distinct a from TAuthor a
  join a.Books b where …` gives each author once (and `Count` counts them once). With `distinct` the
  objects are ordered by what is one for each of them: their properties, a linked object. `order by b.Title` there
  is refused (`hql-distinct-order`; PostgreSQL refuses it too): an author has several. Say which one:
  `select a from TAuthor a join a.Books b group by a order by min(b.Title)`.
  In a `left join` what does not satisfy the condition is not joined, and whoever has nothing left comes
  once, with nothing beside: for a many-to-many list too. A path of several steps is joined all in the way
  that is written: `left join b.Author.Books x` keeps the books with no author.
- Several classes, with no link between them: `from TBook b, TAuthor a where b.Author = a`, the same with
  `cross join` (every row with every row), and a class joined on a condition, `from TAuthor a left join
  TBook b on b.Author = a and b.Pages > 100` (without `on` it is an error: there is `cross join` for that).
  The class of the DAO is the first one; with no `select` the query gives its objects. The classes must be in
  the same database; two can be on the same table, and the fixed filter of each one applies wherever
  the class is named. In `join Name` a link of that name comes before a class. A name with no alias belongs to
  the class that has it: if there is only one class and its links, what the class has is its own, whatever
  the joined ones have; with several classes side by side a name that two of them have is an error
  (`hql-ambiguous`; `id` is a property of all).
- `right join`, for a link, a list (many to many too) or a class: what is joined stays, even with nothing before it
  to go with. `from TBook b right join b.Author a` gives `nil` for the authors with no book. Not with
  `fetch`, nor after a comma. SQLite has it from 3.39.
- `join fetch b.Author` (or `left join fetch`): the linked object is read with the row and put in
  the property, the same object for the same row. It takes no condition: an object that does not
  satisfy it would look like a link that is not there.
- `join fetch a.Books` (a list, many to many too): the authors come with their books. The list is
  read right after the rows, in one statement for all the authors found, so no author comes twice
  and a page is a page of authors. Without `left`, only the authors that have books.
- Lists with no join: `a.Books is empty`, `a.Books is not empty`, `size(a.Books) >= 2` (also in
  `order by`).
- Subqueries, in `where`, `having` and the condition of a join: a query between parentheses about
  any class of the same database. Its rows: `a.id in (select b.Author.id from TBook b where
  b.Pages >= 20)`, `not in`. Whether there are any: `exists (from TBook b where b.Author.id =
  a.id)`, `not exists`. One value, compared like a column: `b.Pages = (select max(x.Pages) from
  TBook x where x.Author.id = b.Author.id)`. Inside, the aliases of the queries around it can be
  named (the nearest wins a name used twice); joins, `group by`, `having`, parameters and other
  subqueries are allowed, `join fetch` is not. A subquery used as a value selects
  exactly one value (an object is its key); the fixed filter of its class applies.
  It can have its own `order by`, `limit` and `offset`: `a.id in (select b.Author.id from TBook b order by
  b.Pages desc limit 2)`. An order with no limit is not written (the objects its paths go through still have to be there). After `in`, `all` and `any`
  MySQL and MariaDB refuse a limit, and get the subquery inside another one; there it cannot name the query around it
  (`hql-sub-limit`, on both: MariaDB cannot do it, and the library does not tell it from MySQL). `exists` and
  `= (select … limit 1)` can, on every database.
  It can start from a link of the query around it, a list or an object: `select a.Name, (select sum(b.Pages) from
  a.Books b) from TAuthor a`, `exists (from b.Author.Books x where x.Pages > b.Pages)`.
  Every row or some row: `b.Pages >= all (select x.Pages from TBook x)`, `:pages = any (select …)`;
  `every` is `all`, `some` is `any`. PostgreSQL, MySQL and MariaDB get `all` and `any` as they are;
  SQLite has neither, and gets `exists` and `not exists` around the subquery; under a `not`, where a
  NULL among the rows makes the result unknown in SQL, it gets a form with the three values, so the
  rows are the same on every database.
  A subquery is also a value of `select`: `select a.Name, (select count(*) from TBook b where
  b.Author.id = a.id) from TAuthor a`.
- Objects compared as objects, by their keys: `b.Author = a`, `b.Author <> a`, `b.Author = :who`
  (the parameter is the key), `a in (select b.Author from TBook b)`, `b.Author is null`. Only with
  `=`, `<>`, `in`, `is null` and as the value of a subquery; two objects of different tables are
  refused. `b member of a.Favourites` and `b in elements(a.Favourites)` say that the object (or
  the key given as a parameter) is one of the items of the list, `not member of` that it is not;
  `exists elements(a.Books)` is `a.Books is not empty`. `max(elements(a.Books))` and `min(…)` are the highest and the
  lowest key of the items, `:book >= all(elements(a.Books))` and `any(elements(…))` compare with the keys of all.
- `a.Born is distinct from :day`, `is not distinct from`: like `<>` and `=`, but NULL is a value like the others, and the
  answer is always true or false.
- Several values together: `(b.Author, b.Pages) = (:who, 20)`, with `<>`, `<`, `<=`, `>`, `>=` (the first that differ
  decide) and `is [not] distinct from`; `(b.AuthorId, b.Pages) in ((1, 10), (3, 40))`; with a subquery that
  selects as many, `(b.AuthorId, b.Pages) in (select x.AuthorId, max(x.Pages) from TBook x group by x.AuthorId)`.
  With `any` only `=`, with `all` only `<>`. They are not a value: not in a `select`, nor before `is null`.
- Queries put together: `union` (each row once), `union all`, `intersect`, `except`:

      select a.Name as name from TAuthor a
      union select b.Title from TBook b where b.Pages > 100
      order by name limit 20

  They select as many values, each of the same type as in the first (whole numbers and numbers with decimals go
  together), or objects of the same class: `from TBook b where … union from TBook b where …` gives managed objects.
  The order, `limit` and `offset` at the end are those of the whole. It is ordered by what the **first** query
  selects: a name given with `as`, a position, the property written there; for an object, one of its own properties
  (not through a link). A query with its own order or limit goes between parentheses: `(from TBook b order by b.Pages
  limit 3) union (…)`. `union` and `except` are read from left to right; `intersect` next to them wants
  parentheses, because the databases do not read it all in the same way. They work as subqueries too, and `Count`
  counts those of objects. No `join fetch` (use `Need`), and not in a fixed filter. A `union` keeps as one the
  texts that the database finds equal: on MySQL and MariaDB `'Rome'` and `'rome'`.
- Values instead of objects: `select b.Title, b.Pages * 2 as twice from TBook b`, read with
  `Rows(Into)` or `FirstRow()` as `TOrmRow` (`AsText(0)`, `AsInteger(Row.IndexOf('twice'))`,
  `AsFloat`, `AsBoolean`, `IsNull`). A name given with `as`, or without (`b.Pages * 2 twice`), can be
  used in `order by`.
- Objects among what is selected, alone, several of them, or with values beside:

      Query := Authors.CreateQuery('select a, count(b) as books from TAuthor a left join a.Books b group by a order by books desc');
      Query.Rows(Rows);
      Writer := TAuthor(Rows[0].AsObject(0));          // by name: AsObject(Row.IndexOf('…'))
      HowMany := Rows[0].AsInteger(1);

      Books.CreateQuery('select b.Author from TBook b where b.Pages > 100').List(Writers);      // a list of authors

  `select b, a`, `select b, b.Author, b.Pages`, `select b.Author`: an alias or a path that ends at a linked object.
  They are the objects of the session: the same one for the same row, whoever reads it, written by
  `Flush` when they change, and `Need` loads a link for all those of a query. `select b.Author` is an inner join, so the
  books with no author give no row. **In a `left join` with nothing `AsObject` is nil** (`select b, a from TBook b
  left join b.Author a`): check it. `IsNull` says it too; read as
  a value, an object is its key. Selecting `b.Author` does not fill the property `Author` of `b`: that is
  `join fetch`, which goes only with queries that give the objects of their own class.
  When a single object is selected, `List` and `First` give it (one for each row, so the same author as
  many times as the books; with `left join b.Author a` and `select a`, nil in the list for the books with none; `select distinct` gives each once); `Rows`
  works too. `AsObject` on a value is an error.
- `group by a`, `group by b.Author`: an object is all its columns, which every database accepts, so `a`, any
  property of `a` and `count(…)` can be selected. `order by a` is by its key. `count(b.Author)` and
  `count(distinct b.Author)` count the objects that are there. None of the three loses a row: the books with no author are a
  group too, unless the query also selects `b.Author` or names one of its properties.
- `count(*)`, `count(b)`, `count(distinct …)`, `sum`, `min`, `max`, `avg`; `group by` and `having`:

      select a.Name, count(b), max(b.Pages) as longest
      from TAuthor a left join a.Books b
      group by a.Name having count(b) > 0 order by longest desc

  As in SQL (and in HQL) whatever is selected without count and the like must be in the `group by`:
  the database says so, not the library. `Count()` is for queries with objects in them: how many `List`, or
  `Rows`, would give (groups and `distinct` included, paging not). `List` and `First` are for queries that give one object.
  An expression can be both grouped by and selected, values and parameters included:
  `select b.Pages / :size, count(*) from TBook b group by b.Pages / :size`. Write it the same way in
  the two places, or give its position: `group by 1`. Inside a subquery, what the query around it is grouped by is not recognized.
- Functions (positions in a text count from 1):

  | Function | What it gives |
  |---|---|
  | `lower(t)`, `upper(t)`, `length(t)` | on SQLite the first two know only the letters from a to z |
  | `concat(t, t, …)` | the texts joined, like `\|\|`: NULL if one of them is |
  | `substring(t, start)`, `substring(t, start, length)`, `substring(t from start for length)` | a part of the text |
  | `left(t, length)`, `right(t, length)` | its first or last characters |
  | `locate(pattern, t)`, `locate(pattern, t, start)`, `position(pattern in t)` | where the pattern is, 0 if it is not there |
  | `replace(t, pattern, replacement)` | every occurrence replaced |
  | `trim(t)`, `trim([leading \| trailing \| both] ['x'] from t)` | without the spaces, or that character, at its ends |
  | `pad(t with length leading \| trailing ['x'])` | as long as that: filled with spaces or that character, or cut |
  | `repeat(t, times)` | the text, that many times |
  | `coalesce(x, y, …)`, `ifnull(x, y)` | the first that is not NULL |
  | `nullif(x, y)` | `x`, or NULL if the two are equal |
  | `least(x, y, …)`, `greatest(x, y, …)` | NULL if one of them is, on every database |
  | `abs(n)`, `sign(n)`, `sqrt(n)`, `power(n, n)` | the last two with decimals |
  | `mod(i, i)` | the same as `%` |
  | `floor(n)`, `ceiling(n)`, `round(n)`, `round(n, places)` | a half goes away from zero: `round(2.5)` is 3, `round(-2.5)` is -3 |
  | `cast(x as Type)`, `str(x)` | `String`; `Integer`, `Int`, `Long`, `Int64`; `Double`, `Float`, `Float64`; `Date`, `TDate`, `LocalDate`; `Time`, `TTime`, `LocalTime`; `DateTime`, `TDateTime`, `LocalDateTime`. To a whole number the decimals are cut. `str(x)` is `cast(x as String)` |
  | `year(d)`, `month(d)`, `day(d)`, `hour(d)`, `minute(d)`, `second(d)` | a whole number, seconds too (in HQL they have a fraction); of an instant, in universal time |
  | `extract(year from d)` … `extract(date from d)`, `extract(time from d)` | the same parts; the date, the time of a date with time |
  | `local date`, `local time`, `local datetime`, `instant` | now: see below |
  | `size(a.Books)` | how many items a list has |

  What is given to a function is checked with the mapping, like the rest: `left(b.Pages, 2)` is an
  error before the database is asked. A parameter that is the character of `trim` and `pad` must be one
  character. They are one line each in `pasbernate.functions`.
- `local date` and its sisters (also `current_date`, `current date`, `current_time`, `current_timestamp`,
  `local_date`…) are the clock of the program, in its zone, sent as a value: one moment for the whole
  query, the same for every database (the `current_date` of SQLite is in universal time, that of a server in
  the zone of its session). A property called `Instant` or `Current_Date` is still the property.
- Where the databases still differ:
  - `/`, `%` by zero, `sqrt` of a negative number: an error on PostgreSQL, NULL on the others;
  - `cast('abc' as Integer)`, a text that is not a date: an error on PostgreSQL, on the others 0, NULL or the
    text as it is;
  - a start before 1 or a negative length, in `substring`, `left`, `right`: each in its own way;
  - `nullif`, `locate`, `case x when 'text'`, `least` of texts compare as the database does: MySQL and MariaDB
    do not look at the case (`locate('B', 'abc')` is 2), the others do; `replace` looks at it everywhere;
  - `str` of a number with decimals has 15 digits at most on SQLite, up to 17 on the others; `round` with places works
    on the decimal digits on PostgreSQL, MySQL and MariaDB, on the binary number on SQLite (`round(1.005, 2)`);
  - `sqrt`, `power`, `floor`, `ceiling` need a SQLite built with its mathematical functions (the distributions
    do), `sign` a SQLite from 3.35.
- `order by` with `asc` and `desc`; the key is always added last, so equal rows keep one sequence. A
  whole number is the position, from 1, of what is selected (`order by 2 desc`; on objects, 1 is their
  key). `nulls first` and `nulls last` say where the rows with no value go; without them it is the
  database that decides: last on PostgreSQL, first on the others (with `desc`, the opposite). MySQL
  and MariaDB do not have them: they get `x is null` before the order. SQLite has them from 3.30.
- `limit 10`, `offset 20` (`offset 20 rows`), after the order, each alone or together: a number or a
  parameter. `SetMax` and `SetFirst` win over them, each over its own: `SetMax(5)` on a query that says
  `limit 10 offset 20` takes 5 rows from the 21st. `Count` ignores all four, `First` and `FirstRow` read
  one row (none with a limit of 0). `fetch first 10 rows only` (`next`, `row`) is `limit 10`.
- A path with dots goes through linked objects, any number of them (`b.Author.Country.Name`): see *Paths
  through links*, below. `id` is the key whatever its name.
- Parameters by name (`:name`), set with `SetText`, `SetInteger`, `SetFloat`, `SetBoolean`,
  `SetDate`, `SetTime`, `SetDateTime`, `SetInstant`. A value for a name the query does not have, a
  parameter left without a value, a value of the wrong type are errors before the database is touched.
- A list as a parameter (Hibernate's `setParameterList`), only after `in`: `b.id in :ids`, `b.id in
  (:ids)`, also among other values:

      Books.CreateQuery('from TBook b where b.id in :ids').SetIntegers('ids', Numbers).List(Found);
      Books.CreateQuery('from TBook b where b.Title not in :titles').SetTexts('titles', Titles).List(Found);

  `SetIntegers` takes a `TList<Int>`, `SetTexts` a `TList<String>`; the values are copied. With an
  empty list `in` finds nothing and `not in` finds every row, those with no value included.
  Each value is a parameter of the statement, so every length is another SQL text: queries with
  lists of many lengths fill the statements a connection keeps prepared (`StatementCache` of `basedb`),
  and push out the others. There is also a limit to the parameters of a statement: 65 535 on
  PostgreSQL, MySQL and MariaDB, 32 766 on SQLite unless it was built with another number; beyond it the
  database refuses (`EOrmData`). And the time to bind grows faster than the list, because `basedb` finds
  each parameter by its name, one after the other (measured on 2027-01-01, one machine):

  | values in the list | SQLite | PostgreSQL | MariaDB | MySQL |
  |---|---|---|---|---|
  | 100 | 1 ms | 1 ms | under 1 ms | 1 ms |
  | 500 | 48 ms | 8 ms | 8 ms | 12 ms |
  | 1 000 | 0.3 s | 29 ms | 30 ms | 30 ms |
  | 5 000 | 30 s | 0.7 s | 0.7 s | 1.7 s |

  A page of a list is fine; for hundreds of values use a subquery, or cut the list into pieces.
- `SetNull('name')`: no value, whatever the type. No comparison with it holds, not even under a
  `not`; `:name is null` does, which gives the optional condition `(:name is null or b.Title =
  :name)`. `null` written in the text is still only for `is null`.
- Numbers, `true`, `false` and texts between quotes can be written in the query, as in HQL. They
  never reach the SQL: like the parameters, they are bound.
- What does not hold is an `EOrmMapping` raised by `CreateQuery`, with the column:
  `query, column 20: the class TBook has no property «Titel»`.

**Paths through links.** As in HQL (*A Guide to Hibernate Query Language* 7.4, 3.2.7: «Implicit joins are always
treated as inner joins. Multiple occurrences of the same implicit join always refer to the same SQL join»),
`b.Author.Name` stands for `join b.Author a` and `a.Name`:

| Written | A book with no author |
|---|---|
| `where b.Author.Name = 'X'`, `select b.Title, b.Author.Name`, `order by b.Author.Name`, `group by b.Author.Name`, `having min(b.Author.Rating) > 4` | is lost, even if only the `order by` names the author; `Count` does not count it either |
| `where b.Author.Name is null` | is lost: this finds the books whose author has no name. The books with no author: `b.Author is null` |
| `where b.Author.Name = 'X' or b.Pages < 10` | **is lost, even if it has 5 pages**: the join comes before the `or`. So for `not (b.Author.Name = 'X')`, `coalesce(b.Author.Name, '-')`, `b.Author.Name not in :names` and `(:name is null or b.Author.Name = :name)` |
| `select b.Author`, `select b, b.Author` | gives no row |
| `b.Author.id`, `b.Author is null`, `b.Author is not null`, `b.Author = :key`, `b.Author = a`, `b.Author in (…)` | stays: there is no join, only the column of the link is looked at |
| `order by b.Author`, `count(b.Author)`, `group by b.Author` alone | stays |
| `b.Author.Books is empty`, `size(b.Author.Books)`, `… member of b.Author.Books` | stays: who is not there has no books |

- In a path of several steps every object gone through must be there; the last one too, if more than its key is asked.
  `b.Author.Country.Name` loses the books with no author and those whose author has no country;
  `b.Author.Country.id` and `b.Author.Country is null` only the first.
- To keep the rows, write the join: `from TBook b left join b.Author a where a.Name = 'X' or b.Pages < 10`, and
  `left join a.Country c` for the next step: `a.Country.Name` would lose the books again.
- Beside a join written in the query: an inner `join b.Author a` is the same join as `b.Author.Name`. A
  `left join b.Author a` is not: `b.Author.Name` is a second join, an inner one, and the row is lost. So for
  `left join fetch b.Author order by b.Author.Name`: give it a name, `left join fetch b.Author a order by a.Name`.
- In a subquery the rows lost are its own: `exists (select … where a.Name = b.Author.Name)` is false for a book with no
  author, and the book is still there for the other side of an `or`. A subquery that selects `b.Author`
  selects its key, with no join: after `not in` mind the NULLs.
- In the condition of a join the rule is the same. `left join TOther x on x.Name = b.Author.Name` loses the books with
  no author, though it is a left join; `left join a.Books b with b.Author.Name = 'X' or b.Pages > 1` does not join a book
  with no author (and a `right join` loses it). A path of the joined table that is in the condition and again in
  `select` is that same join: it loses nothing more.
- `update` and `delete` have no joins in SQL: a path there is a subquery, and the statement asks as well that what it
  goes through exists, so the rows are those of the inner join. `update TBook b set b.Title = b.Author.Name` leaves
  the books with no author alone, and `delete from TBook b where b.Author.Name is null` does not delete them.
- The criteria of the DAO follow the same rule, with the same code: see *The same paths in the criteria*, below.
- The fixed filter of a class (`Where`) cannot go through a link, and a `Formula` is SQL: nothing changes for them.
- An author the class does not see (its fixed filter) is an author that is not there. `b.Author.id` and `b.Author is
  null` do not ask: they look at the column of the link, where `0` is not NULL either (`EmptyIsNull`).

**The same paths in the criteria.** `TOrmExample` names a linked object in the same way, without the alias:

| Written | A book with no author |
|---|---|
| `WhereText('Author.Name', …)`, `WhereNull('Author.Name')`, `OrderBy('Author.Name')`, `FindSorted(…, 'Author.Name', …)`, `CountBy(…, 'Author.Name', …)` | is lost |
| `AnyOf(TOrmExample.Create(nil).WhereText('Author.Name', …).WhereInteger('Pages', …))` | is lost, whatever its pages |
| `WhereInteger('Author.Id', …)`, `WhereInteger('Author', …)`, `WhereNull('Author')`, `OrderBy('Author.Id')`, `OrderBy('Author')`, `CountBy(…, 'Author', …)` | stays: the key is the column of the link |
| `Fetch('Author')` | stays, and its `Author` is nil |
| any of them with `LeftJoin('Author')` | stays: what the author would have is NULL |

- **`LeftJoin('Author')` keeps the rows**, as `root.join("author", JoinType.LEFT)` does in Hibernate. It is said once, in
  any position, and holds for every name of that example that goes through the link: criteria, groups, order, what
  `CountBy` and `SumOf` work on. It goes on the example, not on the group given to `AnyOf`. It reads nothing by
  itself: to read the authors too, `.LeftJoin('Author').Fetch('Author')`.
- `LeftJoin('Author.Country')` keeps the books with no author and those whose author has no country, like `left join
  b.Author.Country c`. With `LeftJoin('Author')` alone, `'Author.Country.Name'` loses both, like `a.Country.Name`.
- `Fetch` by itself is a left join and loses no row (in Hibernate `root.fetch("author")` is an inner one unless it is told
  `JoinType.LEFT`). With a criterion or an order through the same link there is one join, the inner one:
  `Fetch('Author').OrderBy('Author.Name')` loses the books with no author. `Need` and `LoadReferences` are other
  reads: they lose nothing.
- **The count is that of the list**: `CountFiltered`, `CountBy`, `SumOf` and `SumFloatOf` work on the rows that
  `FindFiltered` gives for the same example, so an `OrderBy` through a link counts there too. For a paged table read
  with `FindSorted`, whose first order comes from outside, the total is `CountSorted(Example, FirstProperty)`.
- The order a DAO gives of its own (`DefaultOrder`) follows the rule too: `Into.OrderBy('Author.Name')` loses rows for who
  asks for no order; `Into.LeftJoin('Author').OrderBy('Author.Name')` does not. There `LeftJoin` speaks for that order
  only, not for the criteria of the caller.
- The sample object never joins: only its columns are looked at. An object in `Sample.Author` is ignored, as
  Hibernate's `Example` ignored associations; `Sample.AuthorId`, a column like the others, is a condition.

Where it differs from HQL, on purpose:

| HQL | Here |
|---|---|
| class and property names are case-sensitive | they are not: Pascal names are not |
| a path in the condition of a join, from a class that a `left join` written before may have left empty (`left join b.Author a left join TOther x on x.Name = a.Country.Name`): the country is joined inside the first `left join` | it is joined after it, and a row with no author or no country is lost |
| `true` and `false` need a substitution in the configuration | they are there, also for a Boolean stored as two texts |
| positional parameters `?` | named only |
| `full join` | not there (MySQL and MariaDB do not have it) |
| `join fetch` of a collection: one statement; since version 6 each owner once, and since 7.4 pages are whole | `join fetch a.Books` reads the list right after the rows, once for all the objects found: two statements, each owner once, pages whole. Only from the class of the query, without `with`; the alias of a fetched list cannot be used |
| `elements()`, `indices()` anywhere | `elements()` only after `in`, `exists`, `all`, `any`, and alone inside `max()` and `min()`; no `indices()`: a list has no column for the position |
| `fetch first 10 percent rows`, `with ties` | not there |
| `intersect all`, `except all` | refused (`hql-set-all`): SQLite does not have them |
| `intersect` beside `union` and `except` | wants parentheses (`hql-set-mixed`) |
| tuples anywhere, `(a, b) > all (select …)` | compared with as many values, or with the rows of a subquery by `=`, `<>`, `<`, `<=`, `>`, `>=`, `in`, `= any`, `<> all` |
| a list of any type as a parameter | whole numbers and texts |
| a value of any type in `cast`, `trunc`, `format`, `overlay`, `collate`, logarithms and trigonometry, `extract(week from …)`, durations | not there; no Boolean in `cast` |
| `%` between any numbers, a predicate under `is true` | whole numbers only; a Boolean value only |
| `select new …`; a result of `Object[]` with entities inside | no `select new`; rows are `TOrmRow`, with `AsObject` for the entities |
| a name with no alias that two entities have is ambiguous | so here with several classes side by side; with one class and the links joined to it, the class of the query wins |
| several entities and no `select`: the result type says which ones | the objects of the first class |
| `join fetch` with several entities selected | only with the objects of the class of the query alone |
| subqueries | in conditions (`in`, `exists`, one value, `all`, `any`, `some`, `every`) and among the values of `select`; not in `from` (derived tables, `lateral`) nor in `order by`; there an object selected is its key; on MySQL and MariaDB one with a `limit` after `in`, `all` or `any` cannot name the query around it |
| `update [versioned]`, `delete` | there, with the differences said in *Changing many rows* |
| `insert … select`, `insert … values`, `on conflict`, polymorphic queries | not there |
| `like` and the case of letters | as the database does, like HQL: SQLite (for the letters from a to z), MySQL and MariaDB ignore it, PostgreSQL does not. `ilike` ignores it everywhere |

The words `on`, `limit`, `offset`, `nulls`, `escape` and `ilike` are not reserved: a class can have a
property called `Limit`, and an alias can still be called like one of them. `limit` and `offset` are
the clause when a number or a parameter follows; `on` after the path of a join is the condition when
what follows can start one. `case` too is a name unless a value or `when` follows, `local` and
`current` unless `date`, `time`, `datetime` or `timestamp` do.

**Changing many rows.** `update` and `delete` change rows without reading them as objects:

    Books.CreateQuery('update TBook b set b.Pages = b.Pages + :more, b.Title = upper(b.Title) where b.Author.Name = :name')
      .SetInteger('more', 1).SetText('name', 'Calvino').Execute();                 // executeUpdate: how many rows
    Books.CreateQuery('update versioned TBook b set b.Author = :who where b.id in :ids')…
    Books.CreateQuery('delete from TBook b where not exists (from TOrderLine l where l.Book = b)').Execute();

- `update [versioned] Class [[as] alias] set property = value, … [where …]`, `delete [from] Class [[as]
  alias] [where …]`. To the right of `=` and in `where` goes all that goes in a query: `case`, functions, parameters,
  lists, subqueries (on the same table too), paths with dots (`b.Author.Name`: the rows with no
  author are not changed) and lists (`a.Books is empty`). No `join`, `order by` or `limit`.
- What is set is a property of the class, or a linked object by its key: `b.Author = :who`, `b.Author =
  null`. Not the key, not a computed property, not a property of a linked object, and nothing twice.
- All the values are read from the rows as they were: `set b.A = b.B, b.B = b.A` exchanges them, and a subquery
  sees none of the changes, on every database. Where a database would do otherwise (MySQL and MariaDB assign from left
  to right, and MySQL refuses a subquery on the table that changes; on SQLite a subquery sees the rows already
  changed) the values are worked out in a derived table first. On SQLite this takes `update … from`, 3.33 or later.
- Values are written as conditions compare them: as the column has them. An enumeration by its name or its number, a
  property with a converter by the value of the column (nothing checks that it is a good one), a Boolean with `true` and
  `false` also when it is kept as two texts. `EmptyIsNull` is for the properties of objects: here `''` and `0` are written
  as they are, and NULL is `null` or `SetNull`. A value with decimals does not go into a whole number:
  `cast(… as Integer)`.
- The version of a class goes up only with `update versioned` (as in HQL): without it, who has read the row does
  not notice. A class that is `ReadOnly` refuses both; the rows outside its fixed filter (`Where`) are not touched.
- **Nothing cascades**, as in HQL: `delete` touches neither the linked rows nor the rows in the middle of a
  many-to-many link. Foreign keys, if there are, have their say.
- **The objects already read.** In a transaction `Execute` first writes what is pending (`Flush`), like a query.
  Afterwards the session forgets (`Evict`) the objects of that table, whatever class they were read by:
  reading those rows again gives new objects, as they are now. An object you still hold, or that is in a list or in
  a property of another one, stays as it was, and is not written any more, by a cascade either. Outside a transaction
  nothing is written by itself: if one of the objects to forget has changes, it is an error
  (`hql-change-pending`), and not a change lost. Objects of other units of work know nothing.
- The number is the one the database gives: in an `update` MySQL and MariaDB count the rows that changed, not those
  that already had those values (with `versioned` they all change).

**Queries with a name.** A class can declare its queries with the mapping, as Hibernate's named
queries:

    Into.NamedQuery('longerThan', 'from TBook b where b.Pages > :pages order by b.Pages');

    Books.NamedQuery('longerThan').SetInteger('pages', 100).List(Found);

The text is read once, with the mapping, and its names and types are checked where the links are
(`OrmCheckLinks`, with no database): a query that does not hold stops the program at start-up and
says its name, instead of failing the day someone uses it.

`HqlParse` (unit `pasbernate.hql`) reads a text into a tree once; `Dao.CreateQueryFor(tree)` makes
a query from it any number of times: the tree is never written. The texts given to `CreateQuery` are
read once too, and kept (the first 512 different ones of the program, for every thread): a program that
writes values into its texts, where a parameter belongs, fills that space and is read every time.

### The schema from the classes

`OrmSchemaScript` (unit `pasbernate.schema`) writes the statements that create the tables of the
mapped classes, as Hibernate's SchemaExport (hbm2ddl) does:

    Names := TList<String>.Create();
    Names.Add('TAuthor');
    Names.Add('TBook');
    Script := OrmSchemaScript(Names, odPostgres);        { or Database.Dialect('main') }
    for Index := 0 to Script.Count - 1 do
      Connection.Exec(Script[Index]);

    create table pb_authors (id bigserial primary key, name text, note text, born date, active integer, rating double precision)
    create table pb_books (id bigserial primary key, title text, author_id bigint, pages bigint)
    create table pb_favourites (author_id bigint not null, book_id bigint not null, primary key (author_id, book_id))
    create index ix_pb_books_author_id on pb_books (author_id)
    create index ix_pb_favourites_book_id on pb_favourites (book_id)

It only writes the statements; running them, and when, is yours (a first installation, a test
database, the draft of a migration).

For a database that is already there, two more functions, neither of which changes anything:

    Gaps := OrmSchemaGaps(Database, Names);          { Hibernate's hbm2ddl "validate" }
    for Index := 0 to Gaps.Count - 1 do
      WriteLn(Gaps[Index].Text());

    TAuthor: the database «main» has no table pb_authors
    TAuthor.Favourites: the database «main» has no table pb_favourites (the table in the middle of the link)
    TBook: the table pb_books of the database «main» has no columns author_id, pages

    Draft := OrmSchemaDraft(Database, Names);        { what would bring the database to the classes }

    create table pb_authors (…)
    create table pb_favourites (…)
    alter table pb_books add column author_id bigint
    alter table pb_books add column pages bigint
    create index ix_pb_favourites_book_id on pb_favourites (book_id)
    create index ix_pb_books_author_id on pb_books (author_id)

`OrmSchemaGaps` asks the database one question per table that reads no rows (`where 1 = 0`), and
one per column only when that fails, so it needs no catalog and works the same everywhere. It
looks at names, not at types, and what the database has in addition is not its business. Call it
outside a transaction (on PostgreSQL a failed question would spoil one). `OrmSchemaDraft` is a
draft to read, correct and save as a migration: there is no `update` that applies it for you.

| | SQLite | PostgreSQL | MySQL, MariaDB |
|---|---|---|---|
| the key | `integer primary key` | `bigserial primary key` | `bigint auto_increment primary key` |
| integer | `integer` | `bigint` | `bigint` |
| Boolean | `integer` | `integer` | `integer` |
| number | `real` | `double precision` | `double` |
| text, Boolean stored as text | `text` | `text` | `text` |
| … with `Length('Name', 80)` | `varchar(80)` | `varchar(80)` | `varchar(80)` |
| date, time | `text` | `date`, `time` | `date`, `time` |
| date with time | `text` | `timestamp` | `datetime(3)` |
| instant | `text` | `timestamp with time zone` | `datetime(3)` |

Two classes mapped on the same table give one table with the columns of both. Every many-to-many
link gives its table in the middle; every column a link goes through gets an index. Where the
mapping says nothing else, every column but the key accepts NULL (as in Hibernate) and a text is
`text`. Not written, because the mapping does not know them: defaults, indexes of your own, a
`unique` over several columns, the precision of numbers.

### Lengths and constraints

    procedure TBook.Mapping(Into: TOrmMapping);
    begin
      Into.Table('books');
      Into.Database('main');
      Into.Length('Title', 120);               { varchar(120) }
      Into.NotNull('Title');
      Into.Unique('Isbn');
      Into.EmptyIsNull('Isbn');                { the books with no ISBN do not clash }
      Into.Reference('Author', 'AuthorId');
      Into.EmptyIsNull('AuthorId');            { no author is NULL, not the author 0 }
      Into.ForeignKey('Author');
      Into.ManyToMany('Tags', 'book_tags', 'book_id', 'tag_id');
      Into.ForeignKey('Tags');                 { the two columns of book_tags }
    end;

    create table books (id bigserial primary key, title varchar(120) not null, isbn text unique, author_id bigint,
      constraint fk_books_author_id foreign key (author_id) references authors (id))

They are for the schema and for nothing else: the library does not check a value before writing
it. It is the database that refuses it, if its tables have the constraint, with its own error
(`EOrmDuplicateKey` for a value already there, `EOrmData` for the rest). `OrmSchemaGaps` still
looks at names only: a constraint that the database lacks is not a gap.

- **`Length`** is for a property whose column is a text: a string, an enumeration stored by name, a
  `BooleanAs`, a converter that gives a text. SQLite accepts `varchar(120)`, treats it as `text`
  and **does not count the characters**: there the length is only written down.
- **`NotNull`**: an empty text and a zero are not NULL, unless the mapping says `EmptyIsNull`; with
  both, the database refuses what is left empty. A date never given is always written as NULL. On
  a text key it is worth saying for SQLite, which alone accepts NULL in a key that is not an integer.
- **`Unique`**: NULL never clashes, two empty texts do (`EmptyIsNull`). On MySQL a unique text with
  no length is `varchar(190)`. A unique column has the index of the constraint and no other.
- **`ForeignKey`** names a link. For a `Reference` the column is here; for `Children` it is in the
  table of the items, the same foreign key their `Reference` would declare (said on either side,
  or on both, it is written once; not written if the class of the items is not among those given);
  for `ManyToMany`, the two columns of the table in the middle. A link that may be missing must be
  `EmptyIsNull`: a zero would point to the row 0. The two classes must be in the same database. There is
  no `on delete`: the database refuses to delete a row that others point to. The session deletes the
  rows of a `cascade` "all" list and the rows in the middle of the object it removes, and nothing
  further down: rows that point to those items go first. SQLite obeys foreign keys only on a
  connection where `PRAGMA foreign_keys` is on: `basedb` turns it on for every connection it opens.

The column of a link to a text key takes the length of the key, unless it declares its own. Two
classes on the same table: what one says and the other does not holds for the column; two different
lengths are an error, like two different types.

The script puts a table after those its foreign keys point to. Where tables point to each other in a
circle (a school has a rector, a teacher has a school), on PostgreSQL and MySQL the foreign keys
that close the circle come after the tables, as `alter table … add constraint`; SQLite cannot do
that, but accepts a reference to a table that is not there yet, so it has them all in the
`create table`. If a class is pointed to but is not among those given, its table must already be
in the database.

In the draft (`OrmSchemaDraft`) a column added to a table that is there carries its foreign key and
its `unique` (on SQLite, which cannot add a unique column, a `create unique index` follows). `not
null` would fail, or fill the rows with zeros: the column is added without, and a comment before it
says what to run once the rows have a value.

    -- books.title is «not null» in the mapping: once every row has a value: alter table books alter column title set not null
    alter table books add column title varchar(120)

On SQLite the comment says that the table must be made again: there is no other way.

### Read-only classes, Booleans as text

    Into.ReadOnly();                     { a class that shows a part of a table, or a view }
    Into.BooleanAs('Active', 'Y', 'N');  { the column holds 'Y' or 'N' }

A read-only class is read as any other (`Get`, `Find`, queries, `Fetch`); `Save`, `Update`,
`Delete`, `Persist` and `Remove` raise, and what changes in a managed object is never written. A
Boolean stored as text is written, read, searched (`WhereBoolean`, the sample object) and counted
(`CountBy`) as a Boolean; a text in the column that is neither of the two reads as false.

### Enumerations and converters

A property of an enumerated type is stored as the **name** of its value, in a text column
(JPA's `@Enumerated(STRING)`), unless the mapping says `Into.EnumByNumber('Frequency')`: then it is
its number, in an integer column. The name is what Blaise calls the name: the identifier, or the
display name of the `enum … end` form, so a table can hold the texts a reader sees.

    TMagazineState = enum
      msDraft = ('draft'),
      msOnSale = ('on sale')
    end;

    Magazine.State := msOnSale;                // update pb_magazines set state = 'on sale' …

A **converter** stands between a property and a column of another type (JPA's
`AttributeConverter`): a class with three methods, declared with `Into.Convert`.

    TGramsAsKilograms = class(TOrmConverter)   // grams in the class, kilograms in the table
      function ColumnKind: TOrmKind; override;                 // okFloat
      function ToColumn(Declared: TOrmProperty; const Value: TOrmValue): TOrmValue; override;
      function ToProperty(Declared: TOrmProperty; const Value: TOrmValue): TOrmValue; override;
    end;

    Into.Convert('WeightGrams', TGramsAsKilograms.Create());

To know:

- From the mapping on, the library sees the **column**: conditions, orders and queries on a
  converted property are written with the values of the column (`WhereText('State', ocEqual,
  'on sale')`, `m.Frequency = 2`, `m.WeightGrams < 1`), and the schema has the type of the column.
- A NULL column reads as the first value of the enumeration; a text or a number that is no value
  is refused (`enum-unknown`, with the class and the property). Names are found whatever their case.
- In a search by example an enumeration at its first value (number 0) says nothing, like a zero.
- A descriptor declares the property as `okEnum` and gives name and number together
  (`OrmEnum(TState.NameOf(V), Ord(V))`); the generator writes this for you. With a Blaise
  older than its main branch of 2026-12-30 (commit `742b5a5`) the unit of the descriptors must have a
  name without dots when a class has an enumerated property: those compilers get the names of an
  enumeration wrong when they are asked from a unit whose name has a dot.

### Computed properties: `Formula`

A property the database computes at every read, with no column of its own: Hibernate's `@Formula`.

    Into.Formula('PriceNow', 'case when :today between {alias}.sale_from and {alias}.sale_to '
      + 'then {alias}.sale_price else {alias}.price end');

    Products.FormulaDate('today', Today);        { once, for the whole unit of work }
    Products.CreateQuery('from TProduct p where p.PriceNow < 1000 order by p.PriceNow').List(Found);

It is read with every row, however the row is reached (`Get`, `Find`, a search, a query, a linked
object or list), and it can be used wherever a property can: criteria, orders, `SumOf`, the query
language. It is never written: a value put in the object is ignored by `Save`, `Update` and the
session, and it is not a column for the schema.

The text is SQL, yours, for your database. The columns of the class's own table are written
`{alias}.column`: the ORM puts the right table name in front, also when the class is reached
through a join. A parameter (`:today`) takes the value given with `FormulaInteger`, `FormulaText`,
`FormulaDate` (or `FormulaParam`) on any DAO or on the session: it holds for every DAO of the same
unit of work. A read that meets a formula whose parameter has no value is an error that names it.
The key, the version and the column of a link cannot be formulas.

### A fixed filter: `Where`

A condition every read of the class carries: Hibernate's `@Where`.

    Into.Where('OnSale = true and Price >= :least');

The rows it leaves out do not exist for the class, however they are reached: by key (`Get`, `Find`,
`Exists`), in searches, counts and queries, as a linked object (it reads as none), as an item of a
list, in `size()` and `is empty`. It does not touch what is written: a row the class will not find
can be saved and updated. Two classes on the same table, one with the filter and one without, see
the part and the whole.

It is written in the query language, on the properties of the class alone (formulas included, no
links), and it is read and checked with the mapping: a name that does not exist stops there, with
the text and the column. A value in it is a whole number, `true` or `false`; anything else is a
parameter, given once for the unit of work like those of the formulas (`FormulaDate('today', …)`).
It is translated once for every database: `||`, `limit`, `offset` and `select` have no place in it, nor
have the functions that are not written the same way everywhere. There are `case`, `lower`, `upper`,
`trim(x)`, `length` (on MySQL and MariaDB it counts bytes there), `replace`, `coalesce`, `ifnull`,
`nullif`, `abs`, `mod`. `/` between two whole numbers is a whole number, unless one is a parameter: then
it is what the database does.

## What a subquery costs

Measured on 2026-12-31 with 300 authors and 6 000 books, an index on the column of the link, the
statistics of the tables up to date, the statement cache at 64, each query in a unit of work of
its own; medians of three runs, one machine, the databases on the same machine. The program is in
the tests: `PASBERNATE_BENCH=1 ./build.sh` prints a line for each form and database.

| **The authors with a long book (150 of 300)** | SQLite | PostgreSQL | MariaDB | MySQL |
|---|---|---|---|---|
| `in (select …)` | 1.7 ms | 1.9 ms | 2.2 ms | 2.4 ms |
| `exists` | 1.7 ms | 1.9 ms | 2.1 ms | 2.4 ms |
| `= any` | 1.5 ms | 1.8 ms | 2.3 ms | 2.4 ms |
| `join` and `distinct` | 1.7 ms | 1.9 ms | 2.4 ms | 2.7 ms |
| `in (select …)`, two values instead of objects | 350 µs | 550 µs | 760 µs | 930 µs |
| SQL by hand, two columns | 190 µs | 310 µs | 590 µs | 680 µs |

| **The authors without books (50)** | SQLite | PostgreSQL | MariaDB | MySQL |
|---|---|---|---|---|
| `not exists` | 510 µs | 770 µs | 890 µs | 910 µs |
| `is empty` | 500 µs | 770 µs | 910 µs | 920 µs |
| `size() = 0` | 600 µs | 1.2 ms | 1.3 ms | 1.4 ms |
| `not in (select …)` | 490 µs | 1.1 ms | 1.3 ms | 1.3 ms |
| `<> all` | 490 µs | 1.1 ms | 1.3 ms | 1.3 ms |
| SQL by hand | 60 µs | 180 µs | 320 µs | 310 µs |

| **The longest book of each author (250 of 6 000, correlated subquery)** | SQLite | PostgreSQL | MariaDB | MySQL |
|---|---|---|---|---|
| `= (select max(…))` | 8.6 ms | 13 ms | 4.4 ms | 71 ms |
| `>= all` | 4.4 ms | 7.2 ms | 27 ms | 39 ms |
| SQL by hand | 7.4 ms | 11 ms | 2.8 ms | 70 ms |

| **How many books each author has (300 rows)** | SQLite | PostgreSQL | MariaDB | MySQL |
|---|---|---|---|---|
| subquery in `select` | 530 µs | 1.1 ms | 1.2 ms | 1.4 ms |
| `left join` and `group by` | 670 µs | 1.3 ms | 1.2 ms | 1.7 ms |
| SQL by hand | 250 µs | 740 µs | 850 µs | 940 µs |

| **A query that finds no rows: the cost before the rows** | SQLite | PostgreSQL | MariaDB | MySQL |
|---|---|---|---|---|
| no subquery | 15 µs | 86 µs | 78 µs | 97 µs |
| with one `exists` | 25 µs | 119 µs | 125 µs | 139 µs |
| with three subqueries | 39 µs | 173 µs | 155 µs | 185 µs |
| SQL by hand | 6 µs | 30 µs | 46 µs | 79 µs |

- **The forms of the same question cost the same**: `in`, `exists`, `= any` and a join with
  `distinct` are within a tenth of each other; choose the one that reads best. `= any` is sent as
  `in` and `<> all` as `not in`, which is what they mean (as `<> all`, SQLite and PostgreSQL took
  thirty times as long).
- **Most of the time goes into the objects, not into the query**: the same subquery read as two
  values costs a fifth of the one read as objects, and comes close to SQL written by hand.
- `size(a.Books) = 0` counts all the items to compare with zero: `is empty` or `not exists` stop at
  the first.
- **A correlated subquery runs once for each row of the query around it** (the longest book of each
  author: 6 000 times). It costs what it costs in SQL: the library adds nothing, and which form is
  quicker depends on the database (`>= all` wins on SQLite and PostgreSQL, loses six to one on
  MariaDB).
- **The statistics of the tables count more than the form**: right after loading the 6 000 rows,
  before `analyze`, the same correlated query took 2.9 s on MySQL instead of 71 ms, and 88 ms on
  MariaDB instead of 4.4.
- Each subquery adds 10 to 15 µs of translation on SQLite, and 30 to 60 µs on a server, where the
  database has a longer statement to plan. The text of a query is read once and kept: asking for
  the same query again costs about a microsecond.
- Not measured: more than one connection at a time, tables beyond 6 000 rows, a database on
  another machine.

## What is kept between units of work

Three things are built once and shared by every thread, behind a lock:

- **the plan of a class** (its mapping read and checked, the filter translated): built the first
  time the class is used, thrown away when the declared mappings change (`OrmDeclareMapping`,
  `OrmResetMappings`). A mapping changed *after* it was used is not noticed: declare the mappings at
  startup, or call `OrmMappingsChanged`;
- **a query written in the code** (`CreateQuery('from …')`): its text is read once, up to 512
  different texts. Values belong in parameters: a text with the values written inside is a new text
  at every call, read every time;
- **the check of a query** against classes, properties and types: done once for each state of the
  mappings.

An object of a read-only class keeps no copy of its values (there is nothing to compare when the
unit of work is flushed), as in Hibernate.

## The descriptor

Hibernate finds the properties of a class by reflection. Blaise has none, so each mapped class needs
a `TOrmClass`: the list of its properties with their types, how to read and write each one, how to
create an object, and the linked objects and lists. Classes are found by name through a
`TOrmRegistry` given once with `OrmUseRegistry`.

You do not write descriptors: the generator does, from your sources.

    tools/descriptors/target/pasbernate-descriptors --unit=myapporm --output=src/main/pascal/myapporm.pas \
        src/main/pascal/models/*.pas

It reads the units, finds the classes with a `Mapping` method (`--all`: every class) and writes one
unit with their descriptors, which registers them when the program starts: put it in a `uses` clause
and that is all. Run it before compiling, at every build.

What it describes: the fields and the properties of the `public` and `published` sections, inherited
ones included, of type `string`, integer, `Boolean`, `Float64`, `TDate`, `TTime`, `TDateTime`,
`TInstant`; a member that is another mapped class (a linked object) or a `TList` of one (a linked
list). A member of any other type is left out, and a property with no `write` is taken as computed.
The class needs a constructor with no parameters.

With PasBuild, `plugins/pasbuild-generate` (a plugin that runs the programs writing sources, since
PasBuild has no such phase) does it as `pasbuild generate`; in `pasbuild-plugins.properties`, next to
`project.xml`:

    generate.myapp = path/to/pasbernate-descriptors --unit=myapporm --output=src/main/pascal/myapporm.pas src/main/pascal/models/*.pas

To build the generator: `./build.sh install` here, then `pasbuild compile` in `tools/descriptors`.

A descriptor can still be written by hand (`src/test/pascal/pasbernate.tests.pas` has two), and a
program with its own way of describing classes can give its own `TOrmRegistry`. A class can also be
used with no DAO class of its own: `TOrmEntityDao.CreateFor(Database, 'TAuthor')`.

## Units

| Unit | What it holds |
|---|---|
| `pasbernate.schema` | `OrmSchemaScript`: the `create table` statements from the mapped classes; `OrmSchemaGaps`, `OrmSchemaDraft`: what the database lacks, and the statements for it |
| `pasbernate.core` | `TOrmSession`, `TOrmDao`, `TOrmHql` (a written query), `TOrmExample`, `TOrmIdentityMap`, the plan of a class (`OrmPlanOf`), cascades |
| `pasbernate.hql` | the query language: `HqlParse` reads a text into a tree (no classes, no database) |
| `pasbernate.functions` | the functions of the query language: one line each, with the SQL of every database |
| `pasbernate.mapping` | `TOrmMapping`, mappings declared at start-up, `OrmColumnName`, `OrmIsSqlName` |
| `pasbernate.meta` | the boundary: `TOrmClass` (descriptor), `TOrmRegistry` and the default list `OrmClasses()`, `TOrmDatabase` (the port to a database), `TOrmValue` |
| `pasbernate.basedb` | `TOrmBasedb`, the port over basedb connections, with transactions; `EOrmData`, `EOrmDuplicateKey`, `EOrmNotFound` |
| `pasbernate.generator` | `OrmGenerateDescriptors`: the generator, as a unit (the program in `tools/descriptors` calls it) |
| `pasbernate.faults` | `EOrmMapping` and the texts: every error has a code and its parts, and a host can give its own texts (`OrmUseTexts`) to show them in another language |

SQL is composed by the library: table and column names come from the mapping and are accepted only
if they are plain names; values are always parameters.

A program that has its own database session can skip `pasbernate.basedb` and implement
`TOrmDatabase` itself.

## Building and testing

The project is built with [PasBuild](https://github.com/graemeg/PasBuild); basedb must be in the local
PasBuild repository (`pasbuild install` in its folder).

    ./build.sh            # compiles and runs the tests: OK (63 tests)
    ./build.sh install    # puts the library in the local PasBuild repository

`PASBUILD` and `BLAISE` say where the two programs are. The tests use a SQLite file in a temporary
folder; with `PASBERNATE_TEST_PG`, `PASBERNATE_TEST_MYSQL` (MariaDB) and `PASBERNATE_TEST_MYSQL8`
(MySQL), addresses like `postgres://user:password@host:port/database`, the same scenarios run against
real servers (the tables `pb_authors`, `pb_books`, `pb_favourites`, `pb_countries`, `pb_cities` and `pb_twins`, and those of
the schema tests, whose names start with `ps_`, are created and dropped).

## License

MIT. Hibernate is a trademark of its owner; this project only takes inspiration from it.
