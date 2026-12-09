using BlueSky.Api.Data;
using BlueSky.Api.Services.Contracts;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;
using Npgsql;
using NpgsqlTypes;

var cs = new NpgsqlConnectionStringBuilder {
    Host = Required("DB_HOST"), Port = int.Parse(Required("DB_PORT")),
    Database = Required("DB_NAME"), Username = Required("DB_USER"),
    Password = Required("DB_PASSWORD"), Timeout = 10, CommandTimeout = 20
}.ConnectionString;
var now = TimeProvider.System.GetUtcNow();
var token = Guid.NewGuid().ToString("N");
var results = new List<(string Id,string Description,string Status,string Detail)>();
await Run("HIST-SVC-001","Administrator retrieves contract and ordered renewal history",Success);
await Run("HIST-SVC-002","Non-administrator is rejected",NonAdmin);
await Run("HIST-SVC-003","Administrator from another building is rejected",CrossBuilding);
await Run("HIST-SVC-004","Expired administrator assignment is rejected",ExpiredAdmin);
Console.WriteLine("CONTRACT HISTORY SERVICE TEST SUMMARY");
Console.WriteLine("ID             STATUS  DESCRIPTION");
foreach(var r in results) Console.WriteLine($"{r.Id,-14} {r.Status,-7} {r.Description}");
var passed=results.Count(x=>x.Status=="PASS"); var failed=results.Count(x=>x.Status=="FAIL");
Console.WriteLine($"TOTAL: {passed}/4 PASS; {failed}/4 FAIL");
foreach(var r in results.Where(x=>x.Status=="FAIL")) Console.WriteLine($"FAIL DETAIL {r.Id}: {r.Detail}");
Environment.ExitCode=failed==0?0:1;

async Task Run(string id,string description,Func<Task> test) {
    try { await test(); results.Add((id,description,"PASS","")); }
    catch(Exception e) { results.Add((id,description,"FAIL",e.GetBaseException().Message)); }
}
async Task Success()=>await Tx(async(db,c,t)=>{
    var f=await Fixture(c,t,token+"S"); var contract=await Contract(c,t,f,"HISTSUCCESS1");
    var r1=await Renewal(c,t,contract,f.Admin,new DateOnly(2027,12,31),now.AddDays(-2));
    var r2=await Renewal(c,t,contract,f.Admin,new DateOnly(2028,12,31),now.AddDays(-1));
    var result=await Service(db).GetHistoryAsync(f.Building,contract,f.Admin,CancellationToken.None);
    Check(result.Succeeded,result.ErrorMessage??"History read failed");
    Check(result.History!.Renewals.Count==2,"Expected two renewal rows");
    Check(result.History.Renewals[0].RenewalId==r1 && result.History.Renewals[1].RenewalId==r2,"Renewals not ordered oldest first");
    Check(result.History.Contract.BuildingId==f.Building,"Wrong building in response");
});
async Task NonAdmin()=>await Tx(async(db,c,t)=>{
    var f=await Fixture(c,t,token+"U"); var id=await Contract(c,t,f,"HISTNONADMIN1");
    var result=await Service(db).GetHistoryAsync(f.Building,id,f.NonAdmin,CancellationToken.None);
    Check(!result.Succeeded&&result.ErrorCode=="forbidden","Non-admin was not rejected");
});
async Task CrossBuilding()=>await Tx(async(db,c,t)=>{
    var admin=await Fixture(c,t,token+"A"); var other=await Fixture(c,t,token+"B");
    var id=await Contract(c,t,other,"HISTCROSSBUILDING1");
    var result=await Service(db).GetHistoryAsync(other.Building,id,admin.Admin,CancellationToken.None);
    Check(!result.Succeeded&&result.ErrorCode=="forbidden","Cross-building history access was not rejected");
});
async Task ExpiredAdmin()=>await Tx(async(db,c,t)=>{
    var f=await Fixture(c,t,token+"E"); var id=await Contract(c,t,f,"HISTEXPIREDADMIN1");
    await using(var cmd=new NpgsqlCommand("UPDATE public.building_admin_assignments SET effective_to=@to WHERE building_id=@b AND user_id=@u",c,t)){
        cmd.Parameters.AddWithValue("b",f.Building);cmd.Parameters.AddWithValue("u",f.Admin);
        cmd.Parameters.Add("to",NpgsqlDbType.TimestampTz).Value=now.AddSeconds(-1);await cmd.ExecuteNonQueryAsync();
    }
    var result=await Service(db).GetHistoryAsync(f.Building,id,f.Admin,CancellationToken.None);
    Check(!result.Succeeded&&result.ErrorCode=="forbidden","Expired admin assignment was accepted");
});
ContractHistoryService Service(BlueSkyDbContext db)=>new(db,TimeProvider.System);
async Task Tx(Func<BlueSkyDbContext,NpgsqlConnection,NpgsqlTransaction,Task> action){
    var opts=new DbContextOptionsBuilder<BlueSkyDbContext>().UseNpgsql(cs).Options;
    await using var db=new BlueSkyDbContext(opts); await using var ef=await db.Database.BeginTransactionAsync();
    var c=(NpgsqlConnection)db.Database.GetDbConnection();var t=(NpgsqlTransaction)ef.GetDbTransaction();
    try{await action(db,c,t);}finally{await ef.RollbackAsync();}
}
async Task<FixtureData> Fixture(NpgsqlConnection c,NpgsqlTransaction t,string s){
    var address=await Scalar(c,t,"INSERT INTO public.physical_addresses(country_code,postal_code,city,street_address) VALUES('FI','00100','Helsinki',@v) RETURNING id",("v","HISTORY-"+s));
    var building=await Scalar(c,t,"INSERT INTO public.buildings(physical_address_id,building_plate_number,name,status,timezone) VALUES(@a,@p,'History test','active','Europe/Helsinki') RETURNING id",("a",address),("p","HT-"+s));
    var floor=await Scalar(c,t,"INSERT INTO public.floors(building_id,floor_label) VALUES(@b,'1') RETURNING id",("b",building));
    var apartment=await Scalar(c,t,"INSERT INTO public.apartments(floor_id,apartment_number,status) VALUES(@f,'A1','active') RETURNING id",("f",floor));
    var admin=await Scalar(c,t,"INSERT INTO public.users(email,status) VALUES(@e,'active') RETURNING id",("e","admin-"+s+"@example.invalid"));
    var nonadmin=await Scalar(c,t,"INSERT INTO public.users(email,status) VALUES(@e,'active') RETURNING id",("e","user-"+s+"@example.invalid"));
    await using(var cmd=new NpgsqlCommand("INSERT INTO public.building_admin_assignments(building_id,user_id,effective_from) VALUES(@b,@u,@f)",c,t)){
        cmd.Parameters.AddWithValue("b",building);cmd.Parameters.AddWithValue("u",admin);
        cmd.Parameters.Add("f",NpgsqlDbType.TimestampTz).Value=now.AddDays(-1);await cmd.ExecuteNonQueryAsync();
    }
    var issuer=await Scalar(c,t,"INSERT INTO public.contract_issuers(name) VALUES(@n) RETURNING id",("n","Issuer "+s));
    return new(building,apartment,admin,nonadmin,issuer);
}
async Task<Guid> Contract(NpgsqlConnection c,NpgsqlTransaction t,FixtureData f,string code){
    await using var cmd=new NpgsqlCommand("INSERT INTO public.contracts(building_id,issuer_id,contract_id,normalized_contract_id,apartment_id,valid_from,valid_to,status) VALUES(@b,@i,@c,@n,@a,@vf,@vt,'Active') RETURNING id",c,t);
    cmd.Parameters.AddWithValue("b",f.Building);cmd.Parameters.AddWithValue("i",f.Issuer);cmd.Parameters.AddWithValue("c",code);cmd.Parameters.AddWithValue("n",code);cmd.Parameters.AddWithValue("a",f.Apartment);
    cmd.Parameters.Add("vf",NpgsqlDbType.Date).Value=new DateOnly(2026,1,1);cmd.Parameters.Add("vt",NpgsqlDbType.Date).Value=new DateOnly(2026,12,31);
    return (Guid)(await cmd.ExecuteScalarAsync())!;
}
async Task<Guid> Renewal(NpgsqlConnection c,NpgsqlTransaction t,Guid contract,Guid admin,DateOnly expiry,DateTimeOffset renewed){
    await using var cmd=new NpgsqlCommand("INSERT INTO public.contract_renewal_history(contract_id,previous_valid_to,new_valid_to,renewed_by_user_id,renewed_at) VALUES(@c,@p,@n,@u,@r) RETURNING id",c,t);
    cmd.Parameters.AddWithValue("c",contract);cmd.Parameters.Add("p",NpgsqlDbType.Date).Value=expiry.AddYears(-1);cmd.Parameters.Add("n",NpgsqlDbType.Date).Value=expiry;cmd.Parameters.AddWithValue("u",admin);cmd.Parameters.Add("r",NpgsqlDbType.TimestampTz).Value=renewed;
    return (Guid)(await cmd.ExecuteScalarAsync())!;
}
async Task<Guid> Scalar(NpgsqlConnection c,NpgsqlTransaction t,string sql,params(string Name,object Value)[] ps){
    await using var cmd=new NpgsqlCommand(sql,c,t);foreach(var p in ps)cmd.Parameters.AddWithValue(p.Name,p.Value);return (Guid)(await cmd.ExecuteScalarAsync())!;
}
void Check(bool ok,string message){if(!ok)throw new InvalidOperationException(message);}
string Required(string n)=>Environment.GetEnvironmentVariable(n)??throw new InvalidOperationException($"Missing {n}");
record FixtureData(Guid Building,Guid Apartment,Guid Admin,Guid NonAdmin,Guid Issuer);
