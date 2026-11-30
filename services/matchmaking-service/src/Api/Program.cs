using Microsoft.AspNetCore.Mvc;
using OnlineGame.MatchmakingService.Api.Contracts.Common;
using OnlineGame.MatchmakingService.Api.Middleware;
using OnlineGame.MatchmakingService.Infrastructure;
using OnlineGame.MatchmakingService.Infrastructure.Persistence;

var builder = WebApplication.CreateBuilder(args);

// Add services to the container.

builder.Services.AddControllers();
builder.Services.AddInfrastructure(builder.Configuration);

// CORS liberado SO em Development, para o cliente web de dev (webclient/index.html) consumir a
// API direto do navegador. Nao afeta os ambientes medidos (experimento roda em Production + ghz/k6).
builder.Services.AddCors(options => options.AddPolicy("DevCors",
    policy => policy.AllowAnyOrigin().AllowAnyHeader().AllowAnyMethod()));
builder.Services.Configure<ApiBehaviorOptions>(options =>
{
    options.InvalidModelStateResponseFactory = context =>
    {
        var details = context.ModelState
            .Where(x => x.Value is not null && x.Value.Errors.Count > 0)
            .ToDictionary(
                x => x.Key,
                x => x.Value!.Errors.Select(e => string.IsNullOrWhiteSpace(e.ErrorMessage) ? "Invalid value." : e.ErrorMessage).ToArray());

        var response = new ApiErrorResponse
        {
            Code = "VALIDATION_ERROR",
            Message = "Request validation failed.",
            Details = details
        };

        return new BadRequestObjectResult(response);
    };
});
// Learn more about configuring Swagger/OpenAPI at https://aka.ms/aspnetcore/swashbuckle
builder.Services.AddEndpointsApiExplorer();
builder.Services.AddSwaggerGen();
builder.Services.AddExceptionHandler<GlobalExceptionHandler>();
builder.Services.AddProblemDetails();

var app = builder.Build();

await app.Services.InitializeInfrastructureAsync();
await app.Services.RunSeeder();

// Configure the HTTP request pipeline.
if (app.Environment.IsDevelopment())
{
    app.UseSwagger();
    app.UseSwaggerUI();
    app.UseCors("DevCors");
}

app.UseHttpsRedirection();

app.UseExceptionHandler();

app.UseAuthorization();

app.MapControllers();

app.Run();
