using System.Text;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.Server.Kestrel.Core;
using Microsoft.AspNetCore.Mvc;
using Microsoft.IdentityModel.Tokens;
using Microsoft.OpenApi.Models;
using OnlineGame.InventoryService.Api.Contracts.Common;
using OnlineGame.InventoryService.Api.Grpc;
using OnlineGame.InventoryService.Api.Middleware;
using OnlineGame.Inventory.V1;
using OnlineGame.InventoryService.Infrastructure;
using OnlineGame.InventoryService.Infrastructure.Persistence;
using OnlineGame.InventoryService.Infrastructure.Security;

var builder = WebApplication.CreateBuilder(args);

builder.WebHost.ConfigureKestrel(options =>
{
    // REST (HTTP/1.1) e gRPC (HTTP/2 h2c) precisam de portas separadas em cleartext:
    // um unico endpoint cleartext Http1AndHttp2 nao negocia h2c de forma confiavel
    // (sem TLS/ALPN o Kestrel atende como HTTP/1.1 e o gRPC falha com Unavailable).
    options.ListenAnyIP(8080, listenOptions => listenOptions.Protocols = HttpProtocols.Http1);
    options.ListenAnyIP(8081, listenOptions => listenOptions.Protocols = HttpProtocols.Http2);
});

// Add services to the container.

builder.Services.AddControllers();

// CORS liberado SO em Development, para o cliente web de dev (webclient/index.html) consumir a
// API direto do navegador. Nao afeta os ambientes medidos (experimento roda em Production + ghz/k6).
builder.Services.AddCors(options => options.AddPolicy("DevCors",
    policy => policy.AllowAnyOrigin().AllowAnyHeader().AllowAnyMethod()));
builder.Services.AddGrpc();
builder.Services.AddInfrastructure(builder.Configuration);

// C2 - resolve o segredo do JWT pelo provider configurado (feature flag Secrets:Provider).
//   Local (baseline C0/C1/C3): le Jwt:Secret / JWT_SECRET (segredo estatico).
//   Vault (C2/C4): busca do KV v2 no MESMO path do auth, compartilhando o HS256 e permitindo rotacao.
string jwtSecret;
{
    var secretsProvider = builder.Configuration["Secrets:Provider"];
    if (string.Equals(secretsProvider, "Vault", StringComparison.OrdinalIgnoreCase))
    {
        using var vaultHttp = new HttpClient();
        jwtSecret = await new VaultSecretProvider(vaultHttp, builder.Configuration).GetJwtSecretAsync();
    }
    else
    {
        jwtSecret = await new LocalSecretProvider(builder.Configuration).GetJwtSecretAsync();
    }
}
if (string.IsNullOrWhiteSpace(jwtSecret))
{
    throw new InvalidOperationException("JWT secret was not resolved (provider returned empty).");
}

var jwtSecretBytes = Encoding.UTF8.GetBytes(jwtSecret);
if (jwtSecretBytes.Length < 32)
{
    throw new InvalidOperationException("Jwt:Secret must be at least 32 bytes for HS256.");
}

builder.Services
    .AddAuthentication(JwtBearerDefaults.AuthenticationScheme)
    .AddJwtBearer(options =>
    {
        options.RequireHttpsMetadata = false;
        options.MapInboundClaims = false;
        options.TokenValidationParameters = new TokenValidationParameters
        {
            ValidateIssuer = false,
            ValidateAudience = false,
            ValidateIssuerSigningKey = true,
            IssuerSigningKey = new SymmetricSecurityKey(jwtSecretBytes),
            ValidateLifetime = true,
            ClockSkew = TimeSpan.FromSeconds(30)
        };
    });

builder.Services.AddAuthorization();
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
builder.Services.AddSwaggerGen(options =>
{
    options.AddSecurityDefinition("Bearer", new OpenApiSecurityScheme
    {
        Description = "JWT Authorization header using the Bearer scheme. Example: Bearer {token}",
        Name = "Authorization",
        In = ParameterLocation.Header,
        Type = SecuritySchemeType.Http,
        Scheme = "bearer",
        BearerFormat = "JWT"
    });

    options.AddSecurityRequirement(new OpenApiSecurityRequirement
    {
        {
            new OpenApiSecurityScheme
            {
                Reference = new OpenApiReference
                {
                    Type = ReferenceType.SecurityScheme,
                    Id = "Bearer"
                }
            },
            Array.Empty<string>()
        }
    });
});
builder.Services.AddExceptionHandler<GlobalExceptionHandler>();
builder.Services.AddProblemDetails();

var app = builder.Build();

await app.Services.RunSeeder();

await app.Services.InitializeInfrastructureAsync();

// Configure the HTTP request pipeline.
if (app.Environment.IsDevelopment())
{
    app.UseSwagger();
    app.UseSwaggerUI();
    app.UseCors("DevCors");
}

app.UseExceptionHandler();

app.UseAuthentication();
app.UseAuthorization();

app.MapGrpcService<InventoryGrpcService>();
app.MapControllers();

app.Run();
