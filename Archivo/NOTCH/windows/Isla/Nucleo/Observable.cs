// Base MVVM mínima: notificación de cambios y comandos.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Windows.Input;

namespace Isla.Nucleo;

public abstract class Observable : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;

    protected bool Asignar<T>(ref T campo, T valor, [CallerMemberName] string? nombre = null)
    {
        if (EqualityComparer<T>.Default.Equals(campo, valor)) return false;
        campo = valor;
        Avisar(nombre!);
        return true;
    }

    protected void Avisar(params string[] nombres)
    {
        foreach (var n in nombres) PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(n));
    }
}

public sealed class Comando(Action<object?> accion, Func<object?, bool>? puede = null) : ICommand
{
    public event EventHandler? CanExecuteChanged { add { } remove { } }
    public bool CanExecute(object? p) => puede?.Invoke(p) ?? true;
    public void Execute(object? p) => accion(p);
}
