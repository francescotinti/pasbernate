{ The messages of the library. Every error has a short code (Fault) and its parts (a class name,
  a property name…): the text is composed here, in English, unless the host gives its own
  composer (OrmUseTexts), which is how a program shows them in another language. }
unit pasbernate.faults;

interface

uses
  SysUtils, Generics.Collections;

type
  { The declaration of a class does not hold: the table is missing, a property does not exist,
    a name is not a name; or a DAO is used the wrong way. A programming error, not a data error. }
  EOrmMapping = class(Exception)
  public
    Fault: string;
    Parts: TList<String>;
  end;

  { The host's texts: Compose returns '' for a fault it does not know, and the English text is used. }
  TOrmTexts = class
  public
    function Compose(const Fault: string; Parts: TList<String>): string; virtual; abstract;
  end;

procedure OrmUseTexts(Texts: TOrmTexts);
{ For a descriptor: what was read from the table is not a value of an enumerated property.
  Given is the text, or the number written as text.
    raise OrmEnumRefused('TOrder', 'State', Given); }
function OrmEnumRefused(const TypeName, PropertyName, Given: string): EOrmMapping;
{ Template with %1 … %9 replaced by the parts. }
function OrmFill(const Template: string; Parts: TList<String>): string;
{ The text of a fault: the host's, or the English one; the code itself if nobody knows it. }
function OrmFaultText(const Fault: string; const Parts: array of string): string;
{ The exception, ready to raise: raise OrmFault('no-row', [TypeName, Column, Key]). }
function OrmFault(const Fault: string; const Parts: array of string): EOrmMapping;

implementation

var
  GTexts: TOrmTexts;
  GEnglish: TDictionary<string, string>;

procedure OrmUseTexts(Texts: TOrmTexts);
begin
  GTexts := Texts;
end;

function OrmFill(const Template: string; Parts: TList<String>): string;
var
  Index, Number: Int;
begin
  Result := '';
  Index := 0;
  while Index < Length(Template) do
  begin
    if (Template[Index] = '%') and (Index + 1 < Length(Template)) and (Template[Index + 1] >= '1') and (Template[Index + 1] <= '9') then
    begin
      Number := Ord(Template[Index + 1]) - Ord('1');
      if Number < Parts.Count then
        Result := Result + Parts[Number];
      Index := Index + 2;
    end
    else
    begin
      Result := Result + Copy(Template, Index, 1);
      Index := Index + 1;
    end;
  end;
end;

function ListOf(const Parts: array of string): TList<String>;
var
  Index: Int;
begin
  Result := TList<String>.Create();
  for Index := 0 to High(Parts) do
    Result.Add(Parts[Index]);
end;

function TextOf(const Fault: string; Parts: TList<String>): string;
var
  Template: string;
begin
  Result := '';
  if GTexts <> nil then
    Result := GTexts.Compose(Fault, Parts);
  if Result <> '' then
    Exit;
  if GEnglish.TryGetValue(Fault, Template) then
    Result := OrmFill(Template, Parts)
  else
    Result := Fault;
end;

function OrmFaultText(const Fault: string; const Parts: array of string): string;
begin
  Result := TextOf(Fault, ListOf(Parts));
end;

function OrmFault(const Fault: string; const Parts: array of string): EOrmMapping;
var
  Given: TList<String>;
begin
  Given := ListOf(Parts);
  Result := EOrmMapping.Create(TextOf(Fault, Given));
  Result.Fault := Fault;
  Result.Parts := Given;
end;

function OrmEnumRefused(const TypeName, PropertyName, Given: string): EOrmMapping;
begin
  Result := OrmFault('enum-unknown', [TypeName, PropertyName, Given]);
end;

initialization
  GEnglish := TDictionary<string, string>.Create();
  GEnglish.Add('related-not-described', '%1.%2: the class %3 is not among the described ones');
  GEnglish.Add('related-no-table', '%1.%2: the class %3 does not declare a table');
  GEnglish.Add('link-not-key-of', '%1.%2: the link «%3» is not an integer or text property with a column of the class %4');
  GEnglish.Add('link-kind-of', '%1.%2: the link «%3» of the class %4 and the key of %1 are not of the same kind (number, text)');
  GEnglish.Add('link-kind', '%1.%2: the link «%3» and the key of the class %4 are not of the same kind (number, text)');
  GEnglish.Add('order-not-column', '%1.%2: the order «%3» is not a property with a column of the class %4');
  GEnglish.Add('not-described', 'the class %1 is not among the described ones (nobody knows its properties)');
  GEnglish.Add('bad-table-name', '%1: «%2» is not a table name (letters, digits and underscores)');
  GEnglish.Add('no-database', '%1: the database of the table %2 is missing (Database in the Mapping method)');
  GEnglish.Add('no-such-property', '%1: the class has no property «%2» to store');
  GEnglish.Add('read-only-column', '%1: the property «%2» is read-only, it cannot have a column');
  GEnglish.Add('unstorable-type', '%1: the property «%2» has a type that cannot be stored in a column: exclude it (Skip)');
  GEnglish.Add('bad-column-name', '%1: «%2» (property %3) is not a column name (letters, digits and underscores)');
  GEnglish.Add('same-column', '%1: the properties «%2» and «%3» have the same column, %4');
  GEnglish.Add('key-not-writable', '%1: the key «%2» is not a writable property of the class');
  GEnglish.Add('no-such-link', '%1: the class has no property «%2» that is an object or a list of objects');
  GEnglish.Add('object-not-list', '%1: the property «%2» is an object, not a list: declare it with Reference');
  GEnglish.Add('list-not-object', '%1: the property «%2» is a list, not an object: declare it with Children');
  GEnglish.Add('link-read-only', '%1: the property «%2» is read-only: the DAO could not fill it');
  GEnglish.Add('reference-cascade', '%1.%2: for a linked object (Reference) the cascade is only «save»: removing a row does not remove the one it points to');
  GEnglish.Add('orphans-need-list', '%1.%2: «orphans» is for a list (Children) declared with cascade');
  GEnglish.Add('link-not-key', '%1.%2: the link «%3» is not an integer or text property with a column of the class');
  GEnglish.Add('key-nullable', '%1: the key «%2» cannot be NULL');
  GEnglish.Add('bad-through', '%1.%2: the table in the middle and its two columns must be SQL names (letters, digits and underscores)');
  GEnglish.Add('through-no-cascade', '%1.%2: a many-to-many list has no cascade: its items are never written');
  GEnglish.Add('through-item-unsaved', '%1.%2: an object %3 in the list has no row yet: save it before Flush');
  GEnglish.Add('boolean-texts', '%1: «%2» is stored as text: it must be a Boolean, with two different texts, neither empty');
  GEnglish.Add('read-only-class', '%1 is read-only: %2 is refused');
  GEnglish.Add('version-not-integer', '%1: the version «%2» must be an integer column, not the key, never NULL');
  GEnglish.Add('key-kind', '%1: the key «%2» must be an integer or a text');
  GEnglish.Add('converter-not', '%1: the converter of the property «%2» is not a TOrmConverter');
  GEnglish.Add('converter-kind', '%1: the converter of the property «%2» must give a column of a simple type');
  GEnglish.Add('converter-and-texts', '%1: the property «%2» has a converter and the two texts of a Boolean: one or the other');
  GEnglish.Add('enum-not', '%1: the property «%2» is not of an enumerated type: EnumByName and EnumByNumber are for those');
  GEnglish.Add('enum-unknown', '%1: «%3» is not a value of the property «%2»');
  GEnglish.Add('key-missing', '%1: the key «%2» is a text and the program gives it: it is empty');
  GEnglish.Add('key-is-text', '%1.%2: the key of the class is a text: the method for it is %2ByText');
  GEnglish.Add('key-is-integer', '%1.%2: the key of the class is a number: the method for it has no «ByText»');
  GEnglish.Add('dao-no-table', '%1: the class %2 does not declare a table (its Mapping method)');
  GEnglish.Add('no-entity', '%1.%2: the object is missing');
  GEnglish.Add('other-class', '%1.%2: this DAO stores %3, not %4');
  GEnglish.Add('no-column-for', '%1: %2: the class %3 has no column for the property «%4»');
  GEnglish.Add('criterion-type', '%1: the criterion on the property «%2» of %3 has a value of another type');
  GEnglish.Add('text-only-compare', '%1: «contains» and «starts with» are only for texts, not for the property «%2» of %3');
  GEnglish.Add('negative-range', '%1.FindSome: the rows to skip and to take cannot be negative');
  GEnglish.Add('no-list-declared', '%1.%2: the class %3 does not declare a list «%4» (Children in its Mapping method)');
  GEnglish.Add('no-reference-declared', '%1.%2: the class %3 does not declare a linked object «%4» (Reference in its Mapping method)');
  GEnglish.Add('list-not-empty', '%1.LoadChildren: the list «%2» of %3 already has items: load it into an object just read');
  GEnglish.Add('key-changed', '%1: the key of an object the session manages cannot change (it was %2)');
  GEnglish.Add('row-gone', '%1: the row with %2 = %3 is no longer there: what changed in the object cannot be written');
  GEnglish.Add('list-item-clash', '%1.%2: the list holds a %3 object with the key %4, but the session already manages another one for that row');
  GEnglish.Add('not-managed', '%1.%2: the object is not managed by the session (the one that comes from Find, Require, Query is)');
  GEnglish.Add('no-row', '%1: no row with %2 = %3');
  GEnglish.Add('row-stale', '%1: the row with %2 = %3 was written by someone else after it was read (it had version %4)');
  GEnglish.Add('already-managed', '%1.Persist: the object is already managed by the session: Flush writes what changes');
  GEnglish.Add('persist-clash', '%1.Persist: the session already manages another object for the row %2');
  GEnglish.Add('bad-cascade', 'cascade «%1»: it is «save» or «all»');
  GEnglish.Add('cascade-undeclared', 'cascade: «%1» is not declared with Reference or Children');
  GEnglish.Add('orphans-undeclared', 'orphans: «%1» is not declared with Children');
  GEnglish.Add('no-connection', 'there is no database connection named «%1»');
  GEnglish.Add('no-statement', 'no statement has been prepared');
  GEnglish.Add('to-remove', 'to remove');
  GEnglish.Add('path-too-deep', '%1: %2: «%3» goes through more than one link: only one is followed');
  GEnglish.Add('path-no-link', '%1: %2: «%3»: the class %4 has no linked object «%5» (declare it with Reference)');
  GEnglish.Add('path-through-list', '%1: %2: «%3» goes through the list «%4»: only a linked object (Reference) can be crossed');
  GEnglish.Add('group-only-criteria', '%1: a group of alternatives (AnyOf) carries criteria only: no sample, order, Fetch or group inside');
  GEnglish.Add('sum-not-number', '%1.%2: the property «%3» of %4 is not a number of the kind asked for');
  GEnglish.Add('word-group', 'grouping');
  GEnglish.Add('word-criterion', 'criterion');
  GEnglish.Add('word-order', 'order');
  GEnglish.Add('hql-syntax', 'query, column %1: expected %2, found %3');
  GEnglish.Add('hql-word-end', 'the end of the query');
  GEnglish.Add('hql-word-text', 'a text between quotes');
  GEnglish.Add('hql-word-number', 'a number of at most 18 digits');
  GEnglish.Add('hql-word-quote', 'the closing quote');
  GEnglish.Add('hql-word-param', 'the name of a parameter');
  GEnglish.Add('hql-word-query', 'a word of the query');
  GEnglish.Add('hql-word-comment', 'the end of the comment («*/»)');
  GEnglish.Add('hql-word-escape', 'a text between quotes or a parameter');
  GEnglish.Add('hql-word-rows', 'a whole number or a parameter');
  GEnglish.Add('hql-word-value', 'a value (a property, a number, a text, a parameter)');
  GEnglish.Add('hql-word-name', 'the name of a property');
  GEnglish.Add('hql-word-class', 'the name of a class');
  GEnglish.Add('hql-word-alias', 'an alias');
  GEnglish.Add('hql-word-sub', 'a subquery («select … from …»)');
  GEnglish.Add('hql-word-no-fetch', 'a join without «fetch» (a subquery gives no objects)');
  GEnglish.Add('hql-sub-one', 'query, column %1: a subquery used as a value selects one value («select x from …»)');
  GEnglish.Add('hql-sub-no-table', 'query, column %1: the class «%2» of the subquery has no table');
  GEnglish.Add('hql-sub-database', 'query, column %1: the class «%2» of the subquery is in another database');
  GEnglish.Add('hql-sub-filter', 'a fixed filter cannot have a subquery: write it in a formula');
  GEnglish.Add('hql-wrong-class', '%1: the query is about %2, not about %3');
  GEnglish.Add('hql-no-property', 'query, column %1: the class %2 has no property «%3»');
  GEnglish.Add('hql-through-list', 'query, column %1: «%2» is a list: a dot cannot cross it');
  GEnglish.Add('hql-entity-path', 'query, column %1: «%2» is a linked object, not a value: name one of its properties');
  GEnglish.Add('hql-type', 'query, column %1: %2 and %3 do not go together');
  GEnglish.Add('hql-not-condition', 'query, column %1: a condition is expected here (a comparison, like, in, between, is null)');
  GEnglish.Add('hql-not-value', 'query, column %1: a value is expected here, not a condition');
  GEnglish.Add('hql-null-compare', 'query, column %1: null is tested with «is null» and «is not null»');
  GEnglish.Add('hql-unknown-function', 'query, column %1: unknown function «%2» (there are %3)');
  GEnglish.Add('hql-one-character', 'query, column %1: «%2» takes one character here');  GEnglish.Add('hql-arguments', 'query, column %1: %2 takes %3');
  GEnglish.Add('hql-alias-twice', 'query, column %1: the alias «%2» is already taken');
  GEnglish.Add('hql-join-value', 'query, column %1: «%2» is not a linked object or a list: it cannot be joined');
  GEnglish.Add('hql-fetch-list', 'query, column %1: the list «%2» is fetched only from the class of the query, and without «with»');
  GEnglish.Add('hql-fetch-with', 'query, column %1: «join fetch» of «%2» takes no condition: it would leave empty a link that is there (write it in «where»)');
  GEnglish.Add('hql-fetch-right', 'query, column %1: «right join» does not go with «fetch»: an object with no owner has nowhere to go (use «left join fetch»)');
  GEnglish.Add('hql-fetch-select', 'query, column %1: «join fetch» is for a query that gives the objects of its class: here «select» chooses others');
  GEnglish.Add('hql-right-root', 'query, column %1: «right join» after a comma: write the classes before it with «join … on» or «cross join»');
  GEnglish.Add('hql-join-on', 'query, column %1: a join with the class «%2» needs a condition («on …»), or «cross join»');
  GEnglish.Add('hql-ambiguous', 'query, column %1: «%2» is a property of more than one class of the query (%3): write its alias in front');
  GEnglish.Add('hql-class-no-table', 'query, column %1: the class «%2» has no table');
  GEnglish.Add('hql-class-database', 'query, column %1: the class «%2» is not in the database of the class %3: a query reads one database');
  GEnglish.Add('hql-fetch-parent', 'query, column %1: «join fetch» starts from the class of the query or from an object fetched before');
  GEnglish.Add('hql-sub-many', 'query, column %1: the subquery selects %3 values, and is compared with %2');
  GEnglish.Add('hql-sub-limit', 'on MySQL and MariaDB a subquery with a «limit» after «in», «all» or «any» (or with «nulls first» or «nulls last» on a «union») cannot name the query around it: here it names %1');
  GEnglish.Add('hql-elements', 'query, column %1: «elements()» goes after «in», «exists», «all», «any», or alone inside «max()» and «min()»');
  GEnglish.Add('hql-tuple-place', 'query, column %1: several values between parentheses are compared with as many, or go before «in»');
  GEnglish.Add('hql-tuple-size', 'query, column %1: %2 values are compared with %3');
  GEnglish.Add('hql-group-position', 'query, column %1: «group by %2»: a number here is the position, from 1, of what is selected, which cannot be a count, a sum and the like');
  GEnglish.Add('hql-set-all', 'query, column %1: there is no «%2 all»: SQLite does not have it');
  GEnglish.Add('hql-set-mixed', 'query, column %1: «%2» and «%3» one after the other: say which comes first with parentheses');
  GEnglish.Add('hql-set-size', 'query, column %1: the queries put together select as many values: the first has %2, this one %3');
  GEnglish.Add('hql-set-order', 'query, column %1: queries put together are ordered by what the first of them selects: its name, its position, or a property of an object');
  GEnglish.Add('hql-set-fetch', 'query, column %1: «join fetch» does not go with «union», «intersect» and «except»');
  GEnglish.Add('hql-not-list', 'query, column %1: a list is expected here (alias.List)');
  GEnglish.Add('hql-aggregate-where', 'query, column %1: %2 has no place in «where» or in a join: it goes in «select», «having», «order by»');
  GEnglish.Add('hql-not-entities', '%1: the query selects values, not objects: read it with Rows or FirstRow');
  GEnglish.Add('hql-not-values', '%1: the query gives objects, not values: read it with List or First');
  GEnglish.Add('hql-count-grouped', '%1: Count is for a query that gives objects, alone or with values beside them: this one selects only values');
  GEnglish.Add('hql-distinct-order', 'query, column %1: with «select distinct» the order is a property of the objects selected, or of one they are linked to: %2 can have several for each of them (use «group by» and order by its min or max)');
  GEnglish.Add('hql-change', '%1: the query is an «update» or a «delete»: it is run with Execute, and has no rows to read, to count or to cut');
  GEnglish.Add('hql-not-change', '%1: Execute is for an «update» or a «delete»: this query is read with List, First, Rows or FirstRow');
  GEnglish.Add('hql-change-pending', '%1.Execute: %2 has changes that are not written yet, and the session is about to forget it: call Flush first, or run it in a transaction');
  GEnglish.Add('hql-set-path', 'query, column %1: «set %2»: what is set is a property or a linked object of the class itself');
  GEnglish.Add('hql-set-key', 'query, column %1: «%2» is the key: it cannot change');
  GEnglish.Add('hql-set-computed', 'query, column %1: «%2» is computed (Formula): it cannot be written');
  GEnglish.Add('hql-set-twice', 'query, column %1: «%2» is set more than once');
  GEnglish.Add('hql-no-version', 'query, column %1: «update versioned»: the class %2 has no version');
  GEnglish.Add('hql-row-object', 'the value %1 of the row is not an object');
  GEnglish.Add('hql-row-name', 'the row has no value named «%1»');
  GEnglish.Add('named-query', '%1: the query «%2»: %3');
  GEnglish.Add('no-named-query', '%1.NamedQuery: the class %2 declares no query named «%3»');
  GEnglish.Add('session-no-class', 'the session knows no class «%1»: nobody describes it');
  GEnglish.Add('hql-unknown-class', 'query, column %1: there is no class «%2»');
  GEnglish.Add('where-filter', '%1: the fixed filter «%2»: %3');
  GEnglish.Add('where-own', 'a fixed filter looks only at the properties of its own class, not through a link');
  GEnglish.Add('where-value', 'in a fixed filter a value is a whole number, true or false: anything else is a parameter (:name), given once for the unit of work');
  GEnglish.Add('where-refused', 'there is no place for «%1» in a fixed filter');
  GEnglish.Add('formula-param', 'formula: the parameter «%1» has no value (it is given once for the unit of work: FormulaInteger, FormulaText, FormulaDate)');
  GEnglish.Add('formula-not-stored', '%1: «%2» is computed (Formula): it cannot be the key or the column of a link');
  GEnglish.Add('length-not-text', '%1: the property «%2» has a length, but its column is not a text');
  GEnglish.Add('length-too-short', '%1: the length of the property «%2» must be at least 1 (it is %3)');
  GEnglish.Add('constraint-computed', '%1: «%2» is computed (Formula): it has no column for a length, «not null» or «unique»');
  GEnglish.Add('foreign-key-not-link', '%1: foreign key: «%2» is not a link declared with Reference, Children or ManyToMany');
  GEnglish.Add('foreign-key-database', '%1.%2: a foreign key does not leave its database: %1 is in «%3», %4 in «%5»');
  GEnglish.Add('schema-no-table', '%1: the database «%2» has no table %3');
  GEnglish.Add('schema-no-middle', '%1: the database «%2» has no table %3 (the table in the middle of the link)');
  GEnglish.Add('schema-no-column', '%1: the table %3 of the database «%2» has no column %4');
  GEnglish.Add('schema-no-columns', '%1: the table %3 of the database «%2» has no columns %4');
  GEnglish.Add('schema-not-entity', 'schema: «%1» is not a mapped class (nobody describes it, or it declares no table)');
  GEnglish.Add('schema-two-types', 'schema: the column %2 of the table %1 is %3 for one class and %4 for another');
  GEnglish.Add('hql-param-unknown', 'the query has no parameter «:%1»');
  GEnglish.Add('hql-list-param', 'query, column %1: the parameter «:%2» is a list: it goes only after «in»');
  GEnglish.Add('hql-escape', 'query, column %1: after «escape» goes one character, and with «ilike» not a letter');
  GEnglish.Add('hql-order-position', 'query, column %1: «order by %2»: a number here is the position, from 1, of what is selected');
  GEnglish.Add('hql-param-missing', 'the parameter «:%1» of the query has no value');
  GEnglish.Add('hql-kind-text', 'a text');
  GEnglish.Add('hql-kind-integer', 'an integer');
  GEnglish.Add('hql-kind-float', 'a number with decimals');
  GEnglish.Add('hql-kind-boolean', 'a Boolean');
  GEnglish.Add('hql-kind-date', 'a date');
  GEnglish.Add('hql-kind-time', 'a time');
  GEnglish.Add('hql-kind-datetime', 'a date with time');
  GEnglish.Add('hql-kind-instant', 'an instant');
  GEnglish.Add('hql-kind-other', 'a value of another type');
  GEnglish.Add('hql-one-text', 'one text');
  GEnglish.Add('hql-two-or-more', 'two or more values');

end.
