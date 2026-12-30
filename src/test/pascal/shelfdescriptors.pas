(* Written by the pasbernate generator: do not edit, run it again.
   Descriptors of: TPublisher, TMagazine. *)
unit shelfdescriptors;

interface

uses
  SysUtils, Generics.Collections, DateUtils, pasbernate.mapping, pasbernate.meta, pasbernate.faults, shelf;

type
  TPublisherOrm = class(TOrmClass)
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

  TMagazineOrm = class(TOrmClass)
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

implementation

constructor TPublisherOrm.Create;
begin
  inherited Create();
  AddProperty('Id', okInteger, True, True);
  AddProperty('Founded', okDate, True, True);
  AddNested('Magazines', 'TMagazine', True, True, True);
  AddProperty('Name', okText, True, True);
  AddProperty('Initial', okText, False, True);
end;

function TPublisherOrm.TypeName: string;
begin
  Result := 'TPublisher';
end;

function TPublisherOrm.NewObject: TObject;
begin
  Result := TPublisher.Create();
end;

procedure TPublisherOrm.Declare(Entity: TObject; Into: TOrmMapping);
begin
  TPublisher(Entity).Mapping(Into);
end;

function TPublisherOrm.Load(Entity: TObject; Found: TOrmProperty): TOrmValue;
var
  Given: TPublisher;
begin
  Given := TPublisher(Entity);
  if Found.LowerName = 'id' then
    Exit(OrmInteger(Given.Id));
  if Found.LowerName = 'founded' then
    Exit(OrmDate(Given.Founded));
  if Found.LowerName = 'name' then
    Exit(OrmText(Given.Name));
  if Found.LowerName = 'initial' then
    Exit(OrmText(Given.Initial));
  Result := OrmText('');
end;

procedure TPublisherOrm.Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue);
var
  Given: TPublisher;
begin
  Given := TPublisher(Entity);
  if Found.LowerName = 'id' then
    Given.Id := Value.IntValue;
  if Found.LowerName = 'founded' then
    Given.Founded := Value.Date;
  if Found.LowerName = 'name' then
    Given.Name := Value.Text;
end;

function TPublisherOrm.Child(Entity: TObject; const Name: string): TObject;
var
  Given: TPublisher;
begin
  Given := TPublisher(Entity);
  Result := nil;
end;

procedure TPublisherOrm.SetChild(Entity: TObject; const Name: string; Value: TObject);
var
  Given: TPublisher;
begin
  Given := TPublisher(Entity);
end;

function TPublisherOrm.ItemCount(Entity: TObject; const Name: string): Int;
var
  Given: TPublisher;
begin
  Given := TPublisher(Entity);
  Result := 0;
  if (Name = 'magazines') and (Given.Magazines <> nil) then
    Result := Given.Magazines.Count;
end;

function TPublisherOrm.Item(Entity: TObject; const Name: string; Index: Int): TObject;
var
  Given: TPublisher;
begin
  Given := TPublisher(Entity);
  Result := nil;
  if Name = 'magazines' then
    Result := Given.Magazines[Index];
end;

procedure TPublisherOrm.AddItem(Entity: TObject; const Name: string; Value: TObject);
var
  Given: TPublisher;
begin
  Given := TPublisher(Entity);
  if Name = 'magazines' then
  begin
    if Given.Magazines = nil then
      Given.Magazines := TList<TMagazine>.Create();
    Given.Magazines.Add(TMagazine(Value));
  end;
end;

constructor TMagazineOrm.Create;
begin
  inherited Create();
  AddProperty('Id', okInteger, True, True);
  AddProperty('PublisherId', okInteger, True, True);
  AddProperty('Title', okText, True, True);
  AddProperty('Price', okFloat, True, True);
  AddProperty('Monthly', okBoolean, True, True);
  AddProperty('State', okEnum, True, True);
  AddProperty('Frequency', okEnum, True, True);
  AddProperty('WeightGrams', okInteger, True, True);
  AddNested('Publisher', 'TPublisher', False, True, True);
  AddProperty('Issues', okInteger, True, False);
end;

function TMagazineOrm.TypeName: string;
begin
  Result := 'TMagazine';
end;

function TMagazineOrm.NewObject: TObject;
begin
  Result := TMagazine.Create();
end;

procedure TMagazineOrm.Declare(Entity: TObject; Into: TOrmMapping);
begin
  TMagazine(Entity).Mapping(Into);
end;

function TMagazineOrm.Load(Entity: TObject; Found: TOrmProperty): TOrmValue;
var
  Given: TMagazine;
begin
  Given := TMagazine(Entity);
  if Found.LowerName = 'id' then
    Exit(OrmInteger(Given.Id));
  if Found.LowerName = 'publisherid' then
    Exit(OrmInteger(Given.PublisherId));
  if Found.LowerName = 'title' then
    Exit(OrmText(Given.Title));
  if Found.LowerName = 'price' then
    Exit(OrmFloat(Given.Price));
  if Found.LowerName = 'monthly' then
    Exit(OrmBoolean(Given.Monthly));
  if Found.LowerName = 'state' then
    Exit(OrmEnum(TMagazineState.NameOf(Given.State), Ord(Given.State)));
  if Found.LowerName = 'frequency' then
    Exit(OrmEnum(TFrequency.NameOf(Given.Frequency), Ord(Given.Frequency)));
  if Found.LowerName = 'weightgrams' then
    Exit(OrmInteger(Given.WeightGrams));
  if Found.LowerName = 'issues' then
    Exit(OrmInteger(Given.Issues));
  Result := OrmText('');
end;

procedure TMagazineOrm.Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue);
var
  Given: TMagazine;
  EnumState: TMagazineState;
  EnumFrequency: TFrequency;
begin
  Given := TMagazine(Entity);
  if Found.LowerName = 'id' then
    Given.Id := Value.IntValue;
  if Found.LowerName = 'publisherid' then
    Given.PublisherId := Value.IntValue;
  if Found.LowerName = 'title' then
    Given.Title := Value.Text;
  if Found.LowerName = 'price' then
    Given.Price := Value.FloatValue;
  if Found.LowerName = 'monthly' then
    Given.Monthly := Value.IntValue <> 0;
  if Found.LowerName = 'state' then
  begin
    EnumState := Low(TMagazineState);
    if Value.Kind = okInteger then
    begin
      if TMagazineState.NameOf(TMagazineState(Value.IntValue)) <> '' then
        EnumState := TMagazineState(Value.IntValue)
      else if Value.IntValue <> 0 then
        raise OrmEnumRefused('TMagazine', 'State', IntToStr(Value.IntValue));
    end
    else if (Value.Text <> '') and not TMagazineState.TryFromName(Value.Text, EnumState) then
      raise OrmEnumRefused('TMagazine', 'State', Value.Text);
    Given.State := EnumState;
  end;
  if Found.LowerName = 'frequency' then
  begin
    EnumFrequency := Low(TFrequency);
    if Value.Kind = okInteger then
    begin
      if TFrequency.NameOf(TFrequency(Value.IntValue)) <> '' then
        EnumFrequency := TFrequency(Value.IntValue)
      else if Value.IntValue <> 0 then
        raise OrmEnumRefused('TMagazine', 'Frequency', IntToStr(Value.IntValue));
    end
    else if (Value.Text <> '') and not TFrequency.TryFromName(Value.Text, EnumFrequency) then
      raise OrmEnumRefused('TMagazine', 'Frequency', Value.Text);
    Given.Frequency := EnumFrequency;
  end;
  if Found.LowerName = 'weightgrams' then
    Given.WeightGrams := Value.IntValue;
  if Found.LowerName = 'issues' then
    Given.Issues := Int(Value.IntValue);
end;

function TMagazineOrm.Child(Entity: TObject; const Name: string): TObject;
var
  Given: TMagazine;
begin
  Given := TMagazine(Entity);
  Result := nil;
  if Name = 'publisher' then
    Result := Given.Publisher;
end;

procedure TMagazineOrm.SetChild(Entity: TObject; const Name: string; Value: TObject);
var
  Given: TMagazine;
begin
  Given := TMagazine(Entity);
  if Name = 'publisher' then
    Given.Publisher := TPublisher(Value);
end;

function TMagazineOrm.ItemCount(Entity: TObject; const Name: string): Int;
var
  Given: TMagazine;
begin
  Given := TMagazine(Entity);
  Result := 0;
end;

function TMagazineOrm.Item(Entity: TObject; const Name: string; Index: Int): TObject;
var
  Given: TMagazine;
begin
  Given := TMagazine(Entity);
  Result := nil;
end;

procedure TMagazineOrm.AddItem(Entity: TObject; const Name: string; Value: TObject);
var
  Given: TMagazine;
begin
  Given := TMagazine(Entity);
end;

initialization
  OrmClasses().Add(TPublisherOrm.Create());
  OrmClasses().Add(TMagazineOrm.Create());

end.
